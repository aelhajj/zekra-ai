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
      return 'STEP=no_pending';
    }
    final hint = pending.map((r) => '- ${r.title}').join('\n');
    return 'STEP=unknown_reminder\ntitle: $titleFilter\npending:\n$hint';
  }

  final marked = <String>[];
  for (final reminder in targets) {
    await store.markReminderDone(reminder.uid, scheduler: scheduler);
    marked.add(reminder.title);
  }
  return 'STEP=marked\nreminders: ${marked.join('; ')}';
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
    return 'I need a short title to set a reminder. What should it be about?';
  }
  if (triggerAtRaw.isEmpty) {
    return "I need a time too — say when, like 'at 5pm' or 'tomorrow morning'.";
  }

  final parsed = Chrono.parseDate(triggerAtRaw, ref: now);
  if (parsed == null) {
    return "I couldn't read '$triggerAtRaw' as a time. "
        "Try 'at 5pm' or 'tomorrow morning'.";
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
      return 'STEP=duplicate_check\n$lines';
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
      'at: ${parsed.toLocal().toIso8601String().substring(0, 16)}';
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

String _normalizeTitle(String title) {
  final lower = title.toLowerCase();
  final stripped = lower.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  final tokens = stripped
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty && !_stopwords.contains(t))
      .toList();
  return tokens.join(' ');
}
