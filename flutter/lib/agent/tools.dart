import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../models/enums.dart';
import '../vision/face_embedder.dart';
import '../vision/face_search.dart';
import 'decisions.dart';

/// Dispatch a router decision to the matching tool function.
///
/// Returns a human-readable string for the LLM to reason about.
/// Mirrors Python's `make_tool_map()` dispatch pattern.
Future<String> dispatchTool(
  Decision decision,
  ZekraStore store, {
  FaceEmbedder? embedder,
}) async {
  return switch (decision) {
    Answer() => '', // no tool call needed
    MakeNote(topic: final t, content: final c) => _makeNote(store, t, c),
    Lookup(topic: final t) => _lookup(store, t),
    FindPerson(name: final n) => _findPerson(store, n),
    GetPersonProfile(personId: final id) => _getPersonProfile(store, id),
    ListPeople() => _listPeople(store),
    GetMemories(personId: final id) => _getMemories(store, personId: id),
    GetEvents() => _getEvents(store),
    GetReminders(category: final c) => _getReminders(store, category: c),
    CheckMeds() => _checkMeds(store),
    TodaySummary() => _todaySummary(store),
    IdentifyPerson(imagePath: final p) => await _identifyPerson(store, p, embedder: embedder),
  };
}

// ─── Tool implementations ────────────────────────────────────────────────────

String _findPerson(ZekraStore store, String name) {
  final people = store.findPeopleByName(name.trim());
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

  // Photos via face detections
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

  // Related people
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

  // Group by content and count occurrences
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

  // Sort by count descending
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

  // Due reminders
  final reminders = store.listReminders(pendingOnly: true);
  if (reminders.isNotEmpty) {
    parts.add('Due today:\n${reminders.map((r) => '  - ${_formatReminder(r)}').join('\n')}');
  }

  // Medication adherence check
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
