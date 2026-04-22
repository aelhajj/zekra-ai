import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../models/enums.dart';
import '../vision/face_embedder.dart';
import '../vision/face_search.dart';

/// Tool schemas for flutter_gemma's native function calling.
///
/// Each entry mirrors one of Zekra's domain actions. The model sees these
/// schemas via flutter_gemma's auto-injected tools prompt and emits a
/// FunctionCallResponse when it wants to invoke one; otherwise it replies
/// in prose (no explicit `answer` tool needed).
List<Tool> buildZekraTools() => const [
  Tool(
    name: 'make_note',
    description:
        'Save a short observation the patient just stated: object location, '
        'routine, preference, phone number, family detail. Use this for every '
        'declarative fact the patient tells you.',
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': 'A short slug for the observation, e.g. "keys_location".',
        },
        'content': {
          'type': 'string',
          'description': 'The observation itself, e.g. "on the counter".',
        },
      },
      'required': ['topic', 'content'],
    },
  ),
  Tool(
    name: 'lookup',
    description:
        'Look up where something usually is or what the patient usually does. '
        'Use when the patient asks "where are my X?" or "what do I take with Y?".',
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': 'The topic to look up, e.g. "glasses" or "breakfast_meds".',
        },
      },
      'required': ['topic'],
    },
  ),
  Tool(
    name: 'find_person',
    description: 'Find a person in the knowledge graph by name.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {'type': 'string', 'description': 'The person\'s name.'},
      },
      'required': ['name'],
    },
  ),
  Tool(
    name: 'get_person_profile',
    description:
        'Fetch full profile (relationship, notes, photos, related people) '
        'for a known person id. Prefer find_person when given a name.',
    parameters: {
      'type': 'object',
      'properties': {
        'person_id': {'type': 'string', 'description': 'The person\'s uid.'},
      },
      'required': ['person_id'],
    },
  ),
  Tool(
    name: 'list_people',
    description: 'List everyone the patient knows.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'get_memories',
    description:
        'Retrieve shared memories, optionally scoped to one person by id. '
        'Use when the patient asks about past experiences or old times.',
    parameters: {
      'type': 'object',
      'properties': {
        'person_id': {
          'type': 'string',
          'description': 'Optional person uid to scope memories to one person.',
        },
      },
    },
  ),
  Tool(
    name: 'get_events',
    description:
        'List upcoming events (appointments, scheduled activities).',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'get_reminders',
    description:
        'List pending reminders, optionally filtered by category.',
    parameters: {
      'type': 'object',
      'properties': {
        'category': {
          'type': 'string',
          'description': 'Optional category filter (e.g. "medication").',
        },
      },
    },
  ),
  Tool(
    name: 'check_meds',
    description: 'Report today\'s medication schedule and which doses are taken.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'today_summary',
    description:
        'Summarise what\'s on the patient\'s plate today: reminders + '
        'overdue medication doses. Use when the patient asks about their day.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'identify_person',
    description:
        'Identify the person in a photo from the on-device knowledge graph. '
        'Use only when an image path is available.',
    parameters: {
      'type': 'object',
      'properties': {
        'image_path': {
          'type': 'string',
          'description': 'Local filesystem path to the photo.',
        },
      },
      'required': ['image_path'],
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
  FaceEmbedder? embedder,
}) async {
  switch (name) {
    case 'make_note':
      return _makeNote(store, _str(args, 'topic'), _str(args, 'content'));
    case 'lookup':
      return _lookup(store, _str(args, 'topic'));
    case 'find_person':
      return _findPerson(store, _str(args, 'name'));
    case 'get_person_profile':
      return _getPersonProfile(store, _str(args, 'person_id'));
    case 'list_people':
      return _listPeople(store);
    case 'get_memories':
      return _getMemories(store, personId: _strOrNull(args, 'person_id'));
    case 'get_events':
      return _getEvents(store);
    case 'get_reminders':
      return _getReminders(store, category: _strOrNull(args, 'category'));
    case 'check_meds':
      return _checkMeds(store);
    case 'today_summary':
      return _todaySummary(store);
    case 'identify_person':
      return _identifyPerson(store, _str(args, 'image_path'), embedder: embedder);
    default:
      return "Unknown tool '$name'. Reply to the patient without it.";
  }
}

String _str(Map<String, dynamic> args, String key) =>
    (args[key] as String?)?.trim() ?? '';

String? _strOrNull(Map<String, dynamic> args, String key) {
  final value = args[key];
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

// ─── Tool implementations ────────────────────────────────────────────────────

String _findPerson(ZekraStore store, String name) {
  final people = store.findPeopleByName(name);
  if (people.isEmpty) return "No person found matching '$name'. Try a different name or spelling.";
  return _formatPeople(people);
}

String _getPersonProfile(ZekraStore store, String personId) {
  final person = store.getPersonByUid(personId);
  if (person == null) return "Person '$personId' not found. Use find_person to search first.";

  final lines = [
    'Person: name=${person.name}, relationship=${person.relationship}',
    if (person.description != null) 'description=${person.description}',
    if (person.dateOfBirth != null) 'date_of_birth=${person.dateOfBirth}',
    if (person.notes != null) 'notes=${person.notes}',
  ];

  final faceDetections = person.faceDetections.toList();
  if (faceDetections.isNotEmpty) {
    final photoLabels = <String>{};
    for (final fd in faceDetections) {
      final photo = fd.photo.target;
      if (photo != null) photoLabels.add(photo.label);
    }
    if (photoLabels.isNotEmpty) {
      lines.add('\nPhotos:\n${photoLabels.map((l) => '  - $l').join('\n')}');
    }
  }

  final relationships = store.relationshipsForPerson(personId);
  if (relationships.isNotEmpty) {
    lines.add('\nRelated people:');
    for (final rel in relationships) {
      final other = rel.fromPerson.target?.uid == personId
          ? rel.toPerson.target
          : rel.fromPerson.target;
      if (other != null) {
        lines.add('  - ${other.name} (${rel.relationType})');
      }
    }
  }

  return lines.join('\n');
}

String _getMemories(ZekraStore store, {String? personId}) {
  final memories = personId != null
      ? store.memoriesForPerson(personId)
      : store.listMemories();

  if (memories.isEmpty) {
    return 'No memories found.${personId != null ? ' Try searching without a person filter.' : ''}';
  }

  return memories.take(10).map((m) {
    final parts = ['title=${m.title}', 'description=${m.description}'];
    if (m.date != null) parts.add('date=${m.date}');
    return parts.join(', ');
  }).indexed.map((e) => '${e.$1 + 1}. ${e.$2}').join('\n');
}

String _getEvents(ZekraStore store) {
  final events = store.listEvents();
  if (events.isEmpty) return 'No events found.';
  return events.take(10).map((e) {
    return 'title=${e.title}, event_date=${e.eventDate}, type=${e.eventType}';
  }).indexed.map((e) => '${e.$1 + 1}. ${e.$2}').join('\n');
}

String _getReminders(ZekraStore store, {String? category}) {
  var reminders = store.listReminders(pendingOnly: true);
  if (category != null) {
    reminders = reminders.where((r) => r.category == category).toList();
  }
  if (reminders.isEmpty) {
    return 'No reminders due.${category != null ? " Try without a category filter." : ''}';
  }
  return 'Reminders due soon:\n${reminders.map(_formatReminder).join('\n')}';
}

String _listPeople(ZekraStore store) {
  final people = store.listPeople();
  if (people.isEmpty) return 'No people found in the knowledge graph.';
  return _formatPeople(people);
}

Future<String> _identifyPerson(
  ZekraStore store,
  String imagePath, {
  FaceEmbedder? embedder,
}) async {
  final emb = embedder ?? FaceEmbedder();
  List<double>? vec;
  try {
    vec = await emb.embed(imagePath);
  } catch (_) {
    return "I couldn't detect a face in the photo. Could you try taking another photo with the person's face clearly visible?";
  }

  if (vec == null) {
    return "I couldn't detect a face in the photo. Could you try taking another photo with the person's face clearly visible?";
  }

  final candidates = searchByVector(store, vec);
  if (candidates.isEmpty) {
    return "I don't recognize this person yet. Would you like to take a photo so your family can help me learn who they are?";
  }

  final contexts = getCandidateContext(store, candidates);
  return contexts.map((c) => c.toPromptString()).join('\n---\n');
}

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

  return 'Today\'s medications:\n${lines.join('\n')}';
}

String _todaySummary(ZekraStore store) {
  final parts = <String>[];

  final reminders = store.listReminders(pendingOnly: true);
  if (reminders.isNotEmpty) {
    parts.add('Due today:\n${reminders.map((r) => '  - ${_formatReminder(r)}').join('\n')}');
  }

  final now = DateTime.now();
  final schedules = store.listActiveSchedules();
  if (schedules.isNotEmpty) {
    final overdueLines = <String>[];
    for (final sched in schedules) {
      final times = sched.times;
      final pastDue = _pastDueTimes(times, now);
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

// ─── Helpers ─────────────────────────────────────────────────────────────────

String _formatPeople(List<PersonEntity> people) {
  return people.indexed.map((e) {
    final (i, p) = e;
    final parts = ['id=${p.uid}', 'name=${p.name}', 'relationship=${p.relationship}'];
    if (p.description != null) parts.add('description=${p.description}');
    return '${i + 1}. ${parts.join(', ')}';
  }).join('\n');
}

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
