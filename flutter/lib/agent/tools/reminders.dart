import 'package:chrono_dart/chrono_dart.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';

/// Window around `triggerAt` within which a same-titled pending reminder is
/// treated as a likely duplicate. Five minutes is tight enough to spare
/// genuinely-staggered repeats ("call Sarah at 3pm" and "call Sarah at 3:30")
/// while catching the dementia-repetition case ("remind me to take my pills
/// at 5pm" said three times).
const _duplicateWindow = Duration(minutes: 5);

const _stopwords = {
  'a', 'an', 'and', 'at', 'in', 'me', 'my', 'of', 'on', 'the', 'to',
};

/// `mark_reminder_done` — patient verbally confirmed completing whatever the
/// reminder was for. Filters out medication-category reminders (those have
/// their own dedicated `log_dose_taken` flow + dose-claim window).
///
/// Return shapes:
/// - `STEP=marked` — title matched one or more pending reminders.
/// - `STEP=no_pending` — title given but no non-medication reminders are
///   pending. Model should give a warm ack without "no reminders set" tells.
/// - `STEP=unknown_reminder` + `pending:` list — title didn't match but
///   other reminders exist. Model can retry with the closest title (or ask
///   when none clearly fits) — same retry pattern as STEP=duplicate_check.
///   Also covers the empty-title case: an empty filter matches every pending
///   reminder via substring containment, returning the same pending list so
///   the model asks the patient which one rather than wiping the roster.
///
/// Title match is case-insensitive substring across pending non-medication
/// reminders. On match, cancels the local notification too so a reminder
/// closed at 2:55pm doesn't fire at 3pm.
Future<String> markReminderDone(
  ZekraStore store,
  String titleFilter,
  DateTime now, {
  NotificationScheduler? scheduler,
}) async {
  final needle = titleFilter.toLowerCase();
  final pending = store
      .listReminders(pendingOnly: true)
      .where((r) => r.category != 'medication')
      .toList();
  // Empty title is treated as no match — never wipe the roster on a vague
  // "yeah, did that". Falls through to the unknown_reminder / no_pending
  // branches so the model asks which reminder.
  final targets = needle.isEmpty
      ? <ReminderEntity>[]
      : pending.where((r) => r.title.toLowerCase().contains(needle)).toList();
  if (targets.isEmpty) {
    if (pending.isEmpty) {
      // No reminders at all — patient is just narrating an activity, not
      // closing a tracked reminder. Soft path: acknowledge warmly, do not
      // interrogate. Not on the recoverable-failure list so the model can
      // reply naturally without the strict "do not say 'noted'" nudge.
      return 'STEP=narration_only\n'
          'hint: Nothing to mark — patient is just sharing. Reply with a '
          "warm, short acknowledgment ('Glad to hear it.' / 'Nice.' / "
          "'Good for you.'). Do not ask which reminder.";
    }
    // Some reminders exist but none match the patient's phrasing. Two
    // possibilities the model must judge between:
    //   (a) Patient is narrating an activity NOT on the reminder list →
    //       acknowledge warmly (the pending list is shown so the model can
    //       see whether anything is even close).
    //   (b) Patient meant one of the pending reminders but used different
    //       wording → ask which one.
    // Hint nudges (a) when the candidates look unrelated to the narration.
    final hint = pending.map((r) => '- ${r.title}').join('\n');
    return 'STEP=unknown_reminder\n'
        'title: $titleFilter\n'
        'pending:\n$hint\n'
        'guidance: If the pending titles above are clearly unrelated to what '
        'the patient just said, treat this as narration — acknowledge warmly '
        'without asking "which one". Only ask if a pending title plausibly '
        'matches.';
  }

  final marked = <String>[];
  for (final reminder in targets) {
    await store.markReminderDone(reminder.uid, scheduler: scheduler);
    marked.add(reminder.title);
  }
  return 'STEP=marked\n'
      'reminders: ${marked.join('; ')}\n'
      "hint: Reminder(s) closed. Acknowledge warmly and briefly — 'Got it, "
      "I marked it done.' / 'Glad you took care of that.' Don't recite the "
      "full title back unless it's needed for clarity.";
}

/// `create_reminder` — schedule a reminder firing at a specific time. Runs
/// a fuzzy-title duplicate check first; the model can re-call with
/// `confirm: true` to force-create on a STEP=duplicate_check round-trip.
String createReminder(
  ZekraStore store,
  String title,
  String triggerAtRaw,
  DateTime now, {
  bool confirm = false,
}) {
  if (title.isEmpty) {
    return 'STEP=needs_title\n'
        'hint: Ask the patient what the reminder should be about.';
  }
  if (triggerAtRaw.isEmpty) {
    return 'STEP=needs_time\n'
        "hint: Ask when, like 'at 5pm' or 'tomorrow morning'.";
  }

  final parsed = Chrono.parseDate(_normalizeTriggerAt(triggerAtRaw), ref: now);
  if (parsed == null) {
    return 'STEP=needs_time\n'
        "hint: '$triggerAtRaw' isn't a parseable time. Suggest 'at 5pm' or 'tomorrow morning'.";
  }

  if (!confirm) {
    final matches = _findDuplicateReminders(store, title, parsed);
    if (matches.isNotEmpty) {
      final lines = matches.map((r) {
        final when = r.triggerAt != null
            ? DateTime.tryParse(r.triggerAt!)
                    ?.toLocal()
                    .toIso8601String()
                    .substring(0, 16) ??
                'anytime'
            : 'anytime';
        return '- ${r.title} at $when';
      }).join('\n');
      return 'STEP=duplicate_check\n'
          '$lines\n'
          "hint: A similar reminder is already on the list. DON'T create a "
          "duplicate. Ask the patient if they meant the existing one, or if "
          "they really want a second copy — and only re-call this tool with "
          "`confirm: true` if they confirm.";
    }
  }

  store.putReminder(ReminderEntity(
    uid: 'r_${now.millisecondsSinceEpoch}',
    title: title,
    triggerAt: parsed.toIso8601String(),
    category: 'todo',
  ));
  // Show local wall-clock time. `Chrono.parseDate` returns a UTC DateTime
  // when given a UTC `ref` and a local one when given local — `.toLocal()`
  // normalizes for display so the model never echoes a UTC ISO that looks
  // 4-hours-shifted from what the patient said.
  return 'STEP=created\n'
      'title: $title\n'
      'at: ${parsed.toLocal().toIso8601String().substring(0, 16)}\n'
      "hint: Reminder set. Acknowledge briefly — 'That's set for <time>.' / "
      "'I'll remind you about <title> at <time>.' Use natural language for "
      "the time (3 PM not 15:00).";
}

/// Returns pending reminders whose title fuzzy-matches [title] and whose
/// `triggerAt` falls within [_duplicateWindow] of [parsed].
///
/// Title match: token-Jaccard ≥ 0.5 OR one normalized title is a substring
/// of the other. Cheap, dependency-free, and tolerant of "take my pills" vs
/// "pills" vs "take pills".
List<ReminderEntity> _findDuplicateReminders(
  ZekraStore store,
  String title,
  DateTime parsed,
) {
  final normalized = _normalizeTitle(title);
  if (normalized.isEmpty) return const [];
  final tokens = normalized.split(' ').toSet();
  final earliest = parsed.subtract(_duplicateWindow);
  final latest = parsed.add(_duplicateWindow);

  final matches = <ReminderEntity>[];
  for (final r in store.listReminders(pendingOnly: true)) {
    if (r.triggerAt == null) continue;
    final rTime = DateTime.tryParse(r.triggerAt!);
    if (rTime == null) continue;
    if (rTime.isBefore(earliest) || rTime.isAfter(latest)) continue;

    final rNormalized = _normalizeTitle(r.title);
    if (rNormalized.isEmpty) continue;
    if (rNormalized == normalized ||
        rNormalized.contains(normalized) ||
        normalized.contains(rNormalized)) {
      matches.add(r);
      continue;
    }
    final rTokens = rNormalized.split(' ').toSet();
    final intersect = tokens.intersection(rTokens).length;
    final union = tokens.union(rTokens).length;
    if (union > 0 && intersect / union >= 0.5) {
      matches.add(r);
    }
  }
  return matches;
}

/// Pre-normalize a few patterns that `chrono_dart` 0.1.5 mis-parses. Verified
/// 2026-05-13: `"noon today"` / `"at noon today"` return the ref time instead
/// of 12:00 (the "today" keyword wins, "noon" is dropped). Same for
/// `"midnight today"`. Standalone `"noon"` and `"noon tomorrow"` work fine, so
/// the rewrite is narrowly scoped to the broken combo.
String _normalizeTriggerAt(String raw) {
  return raw
      .replaceAll(
          RegExp(r'\b(at\s+)?noon\s+today\b', caseSensitive: false),
          'today at 12:00')
      .replaceAll(
          RegExp(r'\b(at\s+)?midnight\s+today\b', caseSensitive: false),
          'today at 00:00');
}

String _normalizeTitle(String title) {
  final lower = title.toLowerCase();
  final stripped = lower.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  final tokens = stripped
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty && !_stopwords.contains(t))
      .toList();
  return tokens.join(' ');
}
