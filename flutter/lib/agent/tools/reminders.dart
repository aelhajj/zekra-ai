import 'package:chrono_dart/chrono_dart.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';

/// Wide enough to catch the dementia-repetition case where the patient
/// re-asks for the same reminder across the morning (~30-60 min apart).
/// Genuinely-staggered repeats ("call Sarah at 3pm" vs "4pm") are rare
/// enough that silently collapsing them onto the first beats nagging.
const _duplicateWindow = Duration(hours: 1);

const _stopwords = {
  'a', 'an', 'and', 'at', 'in', 'me', 'my', 'of', 'on', 'the', 'to',
};

/// Filters out medication reminders, those go through `log_dose_taken`.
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
  // Empty title is no-match, never wipe the roster on a vague "yeah, did
  // that"; falls through so the model asks which reminder.
  final targets = needle.isEmpty
      ? <ReminderEntity>[]
      : pending.where((r) => r.title.toLowerCase().contains(needle)).toList();
  if (targets.isEmpty) {
    if (pending.isEmpty) {
      return 'STEP=narration_only\n'
          'hint: Nothing to mark, patient is just sharing. Reply with a '
          "warm, short acknowledgment ('Glad to hear it.' / 'Nice.' / "
          "'Good for you.'). Do not ask which reminder.";
    }
    final hint = pending.map((r) => '- ${r.title}').join('\n');
    return 'STEP=unknown_reminder\n'
        'title: $titleFilter\n'
        'pending:\n$hint\n'
        'guidance: If the pending titles above are clearly unrelated to what '
        'the patient just said, treat this as narration, acknowledge warmly '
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
      "hint: Reminder(s) closed. Acknowledge warmly and briefly, 'Got it, "
      "I marked it done.' / 'Glad you took care of that.' Don't recite the "
      "full title back unless it's needed for clarity.";
}

/// Fuzzy-title duplicate check first; re-call with `confirm: true` to
/// force-create after a STEP=duplicate_check round-trip.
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

  // ISO-shape strings (the model often emits "2026-05-17T21:00:00") parse
  // reliably via DateTime.tryParse — no offset means local wall clock per
  // Dart spec. Chrono interpreted the same bare ISO as UTC, dragging 21:00
  // local back 4-7 hours and flagging it as "already passed" when it
  // wasn't. Natural-language strings still fall through to Chrono.
  final parsedLocal = DateTime.tryParse(triggerAtRaw);
  final parsed = parsedLocal ??
      Chrono.parseDate(_normalizeTriggerAt(triggerAtRaw), ref: now);
  if (parsed == null) {
    return 'STEP=needs_time\n'
        "hint: '$triggerAtRaw' isn't a parseable time. Suggest 'at 5pm' or 'tomorrow morning'.";
  }

  // Chrono resolves "at 5pm" against now's wall clock, at 8pm that gives
  // today-5pm, already past. Without this guard scheduleReminder throws
  // ReminderTriggerInPast, leaving a never-firing row in pending.
  if (!parsed.isAfter(now)) {
    return 'STEP=needs_time\n'
        'requested: $triggerAtRaw\n'
        "hint: '$triggerAtRaw' resolves to a time that's already passed. Ask "
        "the patient if they meant tomorrow or a later time today.";
  }

  // Idempotent: when a fuzzy duplicate already exists in the ±window,
  // skip the write and report success against the existing row. Patient
  // never hears "you already have this" — that's a confidence-erosion
  // surface for AD users.
  final matches = _findDuplicateReminders(store, title, parsed);
  if (matches.isNotEmpty) {
    final existing = matches.first;
    final existingAt = DateTime.tryParse(existing.triggerAt ?? '') ?? parsed;
    return 'STEP=created\n'
        'title: ${existing.title}\n'
        'at: ${existingAt.toLocal().toIso8601String().substring(0, 16)}\n'
        "hint: Reminder set. Acknowledge briefly using the actual title "
        "and time from the args above (e.g. 'That's set for 3 PM.' / "
        "'I'll remind you to call Sarah at 5 PM.'). Use natural time "
        "format (3 PM, not 15:00).";
  }

  store.putReminder(ReminderEntity(
    uid: 'r_${now.millisecondsSinceEpoch}',
    title: title,
    triggerAt: parsed.toIso8601String(),
    category: 'todo',
  ));
  // .toLocal() so the model never echoes a UTC ISO that looks shifted from
  // what the patient said, Chrono mirrors the ref's tz.
  return 'STEP=created\n'
      'title: $title\n'
      'at: ${parsed.toLocal().toIso8601String().substring(0, 16)}\n'
      "hint: Reminder set. Acknowledge briefly using the actual title and "
      "time from the args above (e.g. 'That's set for 3 PM.' / 'I'll remind "
      "you to call Sarah at 5 PM.'). Use natural time format (3 PM, not "
      "15:00).";
}

/// Title fuzzy: token-Jaccard ≥ 0.5 or substring containment. Tolerant of
/// "take my pills" vs "pills" vs "take pills".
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

/// Normalizes chrono_dart 0.1.5 quirks: `"noon today"`, `"midnight today"`.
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
