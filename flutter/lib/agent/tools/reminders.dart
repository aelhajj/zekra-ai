import 'package:chrono_dart/chrono_dart.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';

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
/// their own dedicated `log_dose_taken` flow + dose-claim window). Title is
/// matched case-insensitive substring; without a title, every pending
/// non-medication reminder triggering on or before [now] is closed out.
String markReminderDone(ZekraStore store, String titleFilter, DateTime now) {
  final pending = store.listReminders(pendingOnly: true)
      .where((r) => r.category != 'medication');

  final List<ReminderEntity> targets;
  if (titleFilter.isEmpty) {
    targets = pending.where((r) {
      final triggerAt = r.triggerAt;
      if (triggerAt == null) return true;
      final dt = DateTime.tryParse(triggerAt);
      return dt == null || !dt.isAfter(now);
    }).toList();
  } else {
    final needle = titleFilter.toLowerCase();
    targets = pending
        .where((r) => r.title.toLowerCase().contains(needle))
        .toList();
    if (targets.isEmpty) {
      return 'STEP=unknown_reminder\ntitle: $titleFilter';
    }
  }

  final marked = <String>[];
  for (final reminder in targets) {
    store.markReminderDone(reminder.uid);
    marked.add(reminder.title);
  }
  if (marked.isEmpty) return 'STEP=nothing_due';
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
