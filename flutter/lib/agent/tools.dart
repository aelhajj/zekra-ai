import 'package:chrono_dart/chrono_dart.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../models/enums.dart';

/// Cap on people listed when fuzzy match is ambiguous — long lists overwhelm
/// the patient and the model.
const int _maxAmbiguousPeopleSurfaced = 3;

/// Cap on memories returned for a single person — keeps the tool reply
/// digestible for the model's reply layer.
const int _maxMemoriesSurfaced = 10;

/// Per-conversation state for the `get_help` 3-step protocol.
///
/// Step 1 (`presence`) — acknowledge the patient's feeling without solving.
/// Step 2 (`reflect`) — mirror what they're experiencing back to them.
/// Step 3 (`caregiver`) — surface the caregiver phone verbatim.
///
/// Step 1 has a GPS-driven variant: when `distanceFromHomeKm` is in the
/// close-to-home-but-disoriented window (roughly 0.1–1.5 km), the dispatcher
/// emits `STEP=map_home` instead of `STEP=presence` — surfacing a map button
/// is more actionable than verbal acknowledgement when the patient just needs
/// to find their way back. Subsequent calls fall through to reflect →
/// caregiver as normal if the patient remains distressed.
///
/// State must be reset when a new chat session starts so a returning patient
/// gets the gentle ramp again rather than landing on step 3 cold.
class HelpProtocolState {
  int _step = 0;

  int get nextStep => _step;

  /// Advance one step and return the value that was current before the bump.
  int advance() {
    final current = _step;
    if (_step < 2) _step += 1;
    return current;
  }

  void reset() => _step = 0;
}

/// Tool schemas for flutter_gemma's native function calling.
///
/// Mirrors the seven-tool surface in `backend/agent/tool_schemas.py` (the
/// source of truth shared with the fine-tune data generator). `identify_person`
/// is intentionally absent — image-bearing turns dispatch face matching
/// directly from the UI, bypassing the LLM tool surface.
List<Tool> buildZekraTools() => const [
  Tool(
    name: 'make_note',
    description:
        'Save an observation the patient just stated so it can be recalled '
        'in future conversations. Call whenever the patient mentions an object '
        'location, a daily routine, a preference, or a standing fact.',
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description':
              "Short slug for the subject of the note, e.g. 'keys', 'coffee_preference', 'morning_routine'.",
        },
        'content': {
          'type': 'string',
          'description':
              "The specific observation in the patient's own words, e.g. 'on the kitchen counter'.",
        },
      },
      'required': ['topic', 'content'],
    },
  ),
  Tool(
    name: 'lookup',
    description:
        'Search stored observations for a topic. Use when the patient asks '
        'where something is, what they usually do, or any question about '
        'their daily life and habits.',
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': "Subject to look up, e.g. 'keys', 'wallet', 'morning routine'.",
        },
      },
      'required': ['topic'],
    },
  ),
  Tool(
    name: 'check_meds',
    description:
        "Check today's medication status: what is due and what has been "
        'taken. Use when the patient asks about their pills, medication, or '
        'whether they have already taken a dose today.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'today_summary',
    description:
        "Get today's agenda: due reminders, scheduled events, and any overdue "
        'medication doses. Use when the patient asks what is happening today, '
        'what they need to do, or as the opening when they greet the assistant.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'get_memories',
    description:
        'Retrieve shared memories about a person the patient named. Use when '
        "the patient says 'tell me about X' or wants to remember someone by "
        'name. Photo-driven recognition uses a separate flow.',
    parameters: {
      'type': 'object',
      'properties': {
        'person_name': {
          'type': 'string',
          'description':
              "The person's name as the patient said it. The dispatcher fuzzy-matches against the knowledge graph.",
        },
      },
      'required': ['person_name'],
    },
  ),
  Tool(
    name: 'get_help',
    description:
        "Surface the patient's primary caregiver contact information when "
        'they express distress, disorientation, feeling lost, fear, or '
        'explicitly ask for help. Use when the patient says they do not feel '
        'safe, want to reach someone, sound anxious, or signal they need '
        'human support — not for vague or calm uncertainty (use a plain '
        'reply for those).',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'create_reminder',
    description:
        'Schedule a reminder that will surface to the patient at a specific '
        "time. Use when the patient asks to be reminded of a task with a "
        "trigger time, e.g. 'remind me to water the plant at 5pm'. For "
        'descriptive observations without a trigger time, use make_note. The '
        'tool first runs a duplicate check; on a hit it returns matches '
        'without creating, and you decide whether to acknowledge the '
        'existing reminder or re-call with confirm=true.',
    parameters: {
      'type': 'object',
      'properties': {
        'title': {
          'type': 'string',
          'description': "Short label for the reminder, e.g. 'water the plant'.",
        },
        'trigger_at': {
          'type': 'string',
          'description':
              "When the reminder should fire, in the patient's natural language "
              "— e.g. '5pm', 'tomorrow morning', 'in 2 hours'. Pass the words "
              'through verbatim; the dispatcher parses them. Do not convert to ISO 8601.',
        },
        'confirm': {
          'type': 'boolean',
          'description':
              'Set true to skip the duplicate check and force-create. Use only '
              'after the tool returned STEP=duplicate_check on a previous call '
              "this turn AND you judge the new reminder is genuinely different.",
        },
      },
      'required': ['title', 'trigger_at'],
    },
  ),
];

/// Dispatch a function-call from the model to the matching tool implementation.
///
/// Returns a human-readable string suitable for sanitization + replay as a
/// `Message.toolResponse` back to the model. Unknown tools yield a descriptive
/// error string (not thrown) so the model can recover gracefully.
Future<String> dispatchTool(
  String name,
  Map<String, dynamic> args,
  ZekraStore store, {
  HelpProtocolState? helpState,
  String? caregiverPhone,
  double? distanceFromHomeKm,
  DateTime? now,
}) async {
  switch (name) {
    case 'make_note':
      return _makeNote(store, _str(args, 'topic'), _str(args, 'content'));
    case 'lookup':
      return _lookup(store, _str(args, 'topic'));
    case 'get_memories':
      return _getMemories(store, _str(args, 'person_name'));
    case 'check_meds':
      return _checkMeds(store);
    case 'today_summary':
      return _todaySummary(store, now ?? DateTime.now());
    case 'get_help':
      return getHelpStep(
        helpState ?? HelpProtocolState(),
        caregiverPhone,
        distanceFromHomeKm,
      );
    case 'create_reminder':
      return _createReminder(
        store,
        _str(args, 'title'),
        _str(args, 'trigger_at'),
        now ?? DateTime.now(),
        confirm: _bool(args, 'confirm'),
      );
    default:
      return "Unknown tool '$name'. Reply to the patient without it.";
  }
}

String _str(Map<String, dynamic> args, String key) =>
    (args[key] as String?)?.trim() ?? '';

bool _bool(Map<String, dynamic> args, String key) {
  final value = args[key];
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  return false;
}

// ─── Tool implementations ────────────────────────────────────────────────────

String _makeNote(ZekraStore store, String topic, String content) {
  final note = NoteEntity(
    uid: 'n_${DateTime.now().millisecondsSinceEpoch}',
    topic: topic,
    content: content,
    category: DecayCategory.volatile_.value,
  );
  store.putNote(note);
  return 'Noted: ${note.topic} = ${note.content} (id: ${note.uid})';
}

String _lookup(ZekraStore store, String topic) {
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) return "No observations found for '$topic'. I don't have that information yet.";

  final counts = <String, int>{};
  final latest = <String, DateTime>{};
  for (final note in notes) {
    counts[note.content] = (counts[note.content] ?? 0) + 1;
    final observed = DateTime.tryParse(note.observedAt) ?? DateTime.now();
    final prev = latest[note.content];
    if (prev == null || observed.isAfter(prev)) {
      latest[note.content] = observed;
    }
  }

  final sorted = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

  final lines = sorted.map((entry) {
    final count = entry.value;
    final lastObserved = latest[entry.key]!;
    final isCurrent = entry.key == sorted.first.key;
    final tag = isCurrent ? 'CURRENT' : 'alternative (${count}x)';
    return '- ${entry.key} [$tag, last: ${lastObserved.toIso8601String().substring(0, 16)}]';
  });

  return "Observations for '$topic':\n${lines.join('\n')}";
}

/// Fuzzy-match `personName` against the knowledge graph and return memories.
///
/// Strategy: ObjectBox `contains` (case-insensitive) catches "Sarah" vs
/// "Sarah Smith"; on miss, we fall back to a token-overlap pass so nicknames
/// the model echoes verbatim ("my daughter") still surface a candidate the
/// reply layer can hedge on.
String _getMemories(ZekraStore store, String personName) {
  if (personName.isEmpty) {
    return 'I need a name to look up memories for. Tell me who you mean.';
  }

  final candidates = _resolvePerson(store, personName);
  if (candidates.isEmpty) {
    return "I don't have anyone named '$personName' in your circle yet.";
  }

  // Single confident match — return their memories. Multiple matches —
  // surface the ambiguity so the reply layer can ask which one.
  if (candidates.length > 1) {
    final names = candidates
        .take(_maxAmbiguousPeopleSurfaced)
        .map((p) => p.name)
        .join(', ');
    return "Multiple people match '$personName': $names. Ask which one.";
  }

  final person = candidates.first;
  final memories = store.memoriesForPerson(person.uid);
  if (memories.isEmpty) {
    return 'No shared memories saved for ${person.name} yet.';
  }

  final lines = memories.take(_maxMemoriesSurfaced).indexed.map((entry) {
    final (i, m) = entry;
    final parts = ['title=${m.title}', 'description=${m.description}'];
    if (m.date != null) parts.add('date=${m.date}');
    return '${i + 1}. ${parts.join(', ')}';
  });
  return 'Memories with ${person.name} (${person.relationship}):\n${lines.join('\n')}';
}

List<PersonEntity> _resolvePerson(ZekraStore store, String personName) {
  final exact = store.findPeopleByName(personName);
  if (exact.isNotEmpty) return exact;

  // Token-overlap fallback: split "uncle ahmad" → ["uncle", "ahmad"], try
  // each token against the store, pick people that match any non-trivial token.
  final tokens = personName
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.length >= 3)
      .toSet();
  if (tokens.isEmpty) return const [];

  final hits = <String, PersonEntity>{};
  for (final token in tokens) {
    for (final person in store.findPeopleByName(token)) {
      hits[person.uid] = person;
    }
  }
  return hits.values.toList();
}

String _checkMeds(ZekraStore store) {
  final schedules = store.listActiveSchedules();
  if (schedules.isEmpty) {
    return 'No medication schedules found. A caregiver can set these up for you.';
  }

  final lines = schedules.map((sched) {
    final med = '${sched.medication} ${sched.dosage}';
    final times = sched.times.join(', ');
    final logs = store.logsForSchedule(sched.uid, todayOnly: true);
    final status = logs.isNotEmpty ? 'TAKEN' : 'PENDING';
    return '- $med at $times — $status';
  });

  return "Today's medications:\n${lines.join('\n')}";
}

String _todaySummary(ZekraStore store, DateTime now) {
  final parts = <String>[];

  final reminders = store.listReminders(pendingOnly: true);
  if (reminders.isNotEmpty) {
    parts.add('Due today:\n${reminders.map((r) => '  - ${_formatReminder(r)}').join('\n')}');
  }

  final schedules = store.listActiveSchedules();
  if (schedules.isNotEmpty) {
    final overdueLines = <String>[];
    for (final sched in schedules) {
      final pastDue = _pastDueTimes(sched.times, now);
      final logs = store.logsForSchedule(sched.uid, todayOnly: true);
      final outstanding = pastDue.length - logs.length;
      if (outstanding > 0) {
        final missingFrom = pastDue[pastDue.length - outstanding];
        overdueLines.add('  - ${sched.medication} ${sched.dosage} (scheduled $missingFrom)');
      }
    }
    if (overdueLines.isNotEmpty) {
      parts.add('Overdue medication doses:\n${overdueLines.join('\n')}');
    }
  }

  if (parts.isEmpty) return "Nothing scheduled for today. It's a quiet day!";
  return parts.join('\n\n');
}

/// Window where surfacing the map-home button is more useful than verbal
/// presence. Below 0.1 km the patient is essentially at home (map is silly,
/// and GPS jitter at this scale is unreliable); at or above 1.5 km walking
/// back isn't realistic and the verbal ramp / caregiver flow is the right
/// tool.
const mapHomeMinKm = 0.1;
const mapHomeMaxKm = 1.5;

/// Pure protocol logic for `get_help`. Public so it can be unit-tested
/// without spinning up a `ZekraStore`. Branches the response based on call
/// count (`state.nextStep`) and optional GPS distance from home.
String getHelpStep(
  HelpProtocolState state,
  String? caregiverPhone,
  double? distanceFromHomeKm,
) {
  // First-call branching: GPS shows the patient is close to home but
  // disoriented — surface the map-home button instead of the verbal ramp.
  // Consume a step so a follow-up call escalates to reflect.
  if (state.nextStep == 0 &&
      distanceFromHomeKm != null &&
      distanceFromHomeKm > mapHomeMinKm &&
      distanceFromHomeKm < mapHomeMaxKm) {
    state.advance();
    return 'STEP=map_home\n'
        'Guidance: patient is close to home but disoriented. Surface the '
        'map-home button. One warm sentence — "you\'re close to home, the '
        'way is on your screen" — no further questions.';
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence\nGuidance: stay with the patient. Acknowledge the feeling in one warm sentence — no solution, no caregiver mention yet.';
    case 1:
      return 'STEP=reflect\nGuidance: reflect back what you sense ("you sound worried"). Ask one gentle, open question to keep them talking — still no caregiver yet.';
    default:
      final phone = (caregiverPhone == null || caregiverPhone.isEmpty)
          ? 'no caregiver phone saved yet'
          : caregiverPhone;
      return "STEP=caregiver\nCaregiver phone: $phone\nGuidance: surface the phone verbatim and encourage the patient to tap and call when they're ready. Don't claim to dial — the patient (or someone with them) makes the call.";
  }
}

/// Window around `triggerAt` within which a same-titled pending reminder is
/// treated as a likely duplicate. Five minutes is tight enough to spare
/// genuinely-staggered repeats ("call Sarah at 3pm" and "call Sarah at 3:30")
/// while catching the dementia-repetition case ("remind me to take my pills
/// at 5pm" said three times).
const _duplicateWindow = Duration(minutes: 5);

String _createReminder(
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
    return "I couldn't read '$triggerAtRaw' as a time. Try 'at 5pm' or 'tomorrow morning'.";
  }

  if (!confirm) {
    final matches = _findDuplicateReminders(store, title, parsed);
    if (matches.isNotEmpty) {
      final lines = matches.map((r) {
        final when = r.triggerAt != null
            ? DateTime.tryParse(r.triggerAt!)?.toIso8601String().substring(0, 16) ??
                'anytime'
            : 'anytime';
        return '- ${r.title} at $when';
      }).join('\n');
      return 'STEP=duplicate_check\n'
          'Found pending reminders that look similar:\n'
          '$lines\n'
          'Guidance: if the patient is repeating an existing reminder, '
          "acknowledge it warmly and don't create a new one. If you judge "
          'this is genuinely a different intent (different task, different '
          'time the patient said), call create_reminder again with the same '
          'title and trigger_at plus confirm=true.';
    }
  }

  final reminder = ReminderEntity(
    uid: 'r_${now.millisecondsSinceEpoch}',
    title: title,
    triggerAt: parsed.toIso8601String(),
    category: 'todo',
  );
  store.putReminder(reminder);
  return 'STEP=created\n'
      'Reminder set: $title at ${parsed.toIso8601String().substring(0, 16)}\n'
      'Guidance: confirm warmly in one sentence. Do not mention the id, the '
      'database, or the ISO timestamp.';
}

/// Returns pending reminders whose title fuzzy-matches `title` and whose
/// `triggerAt` falls within [_duplicateWindow] of `parsed`.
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

const _stopwords = {
  'a',
  'an',
  'and',
  'at',
  'in',
  'me',
  'my',
  'of',
  'on',
  'the',
  'to',
};

String _normalizeTitle(String title) {
  final lower = title.toLowerCase();
  final stripped = lower.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  final tokens = stripped
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty && !_stopwords.contains(t))
      .toList();
  return tokens.join(' ');
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String _formatReminder(ReminderEntity r) {
  final when = r.triggerAt != null
      ? (DateTime.tryParse(r.triggerAt!)?.toIso8601String().substring(11, 16) ?? 'anytime')
      : 'anytime';
  final body = r.content.isNotEmpty ? ' — ${r.content}' : '';
  var suffix = '';
  if (r.medSchedule.targetId != 0) suffix = ' (medication)';
  if (r.event.targetId != 0) suffix = ' (event)';
  return '$when: ${r.title}$body$suffix';
}

List<String> _pastDueTimes(List<String> times, DateTime now) {
  final past = <String>[];
  for (final t in times) {
    final parts = t.split(':');
    if (parts.length < 2) continue;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) continue;
    final scheduled = DateTime(now.year, now.month, now.day, hour, minute);
    if (!scheduled.isAfter(now)) past.add(t);
  }
  return past;
}
