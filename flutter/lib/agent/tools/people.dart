import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/relations.dart';
import '../tool_attachments.dart';

const int _maxAmbiguousPeopleSurfaced = 3;
// Latest memory only — surfacing multiple memories confused the model into
// reciting all of them or picking the wrong one. One = clear signal.
const int _maxMemoriesPerPersonCard = 1;
const int _maxMemoryKeywordHits = 5;
const int _maxPersonGalleryPhotos = 12;

/// Cascade: name → relation alias → memory keyword → none. Deterministic
/// classification so tool-selection stays simple for the small LM.
String tellMeAbout(
  ZekraStore store,
  String query, {
  ToolAttachmentSink? attachments,
}) {
  if (query.isEmpty) {
    // Recoverable failure, chat_flow.dart picks up `needs_query` from
    // _recoverableFailureSteps and forces a clarifying-question retry.
    return 'STEP=needs_query\n'
        "hint: No name was given. Ask warmly who they meant. Don't pick a name yourself.";
  }

  // Self-query: chat_flow's pre-router maps "who am I" / "what's my name"
  // to query="me". Source the answer from PatientProfileEntity — the SELF
  // PersonEntity is filtered out of findPeopleByName, and we want the
  // patient's actual profile name + description anyway.
  const _selfTokens = {'me', 'myself', 'i'};
  if (_selfTokens.contains(query.trim().toLowerCase())) {
    final profiles = store.patientProfileBox.getAll();
    if (profiles.isNotEmpty) {
      final profile = profiles.first;
      final name = profile.name.trim();
      final description = (profile.description ?? '').trim();
      final lines = <String>['STEP=self_profile'];
      if (name.isNotEmpty) lines.add('name: $name');
      if (description.isNotEmpty) lines.add('description: $description');
      lines.add(
        "hint: Asking about themselves. Reply warmly with their name from above.",
      );
      return lines.join('\n');
    }
  }

  final byName = store.findPeopleByName(query);
  if (byName.isNotEmpty) {
    return _renderPeopleStep(store, query, byName, attachments);
  }

  final role = RelationRole.fromAlias(query);
  if (role != null) {
    var byRelation = store.findPeopleByRelationToSelf(role);
    // "brother"/"sister", "mom"/"dad", "son"/"daughter", "husband"/"wife"
    // all map to a gender-neutral role (sibling/parent/child/spouse) but
    // the caregiver clearly meant one gender — filter so "my brother"
    // never returns sisters. Persons without a recorded gender stay in
    // the result so a half-populated KG doesn't silently hide matches.
    final genderHint = RelationRole.genderHintFromAlias(query);
    if (genderHint != null) {
      byRelation = byRelation
          .where((p) => p.gender == null || p.gender == genderHint)
          .toList();
    }
    if (byRelation.isNotEmpty) {
      return _renderPeopleStep(store, query, byRelation, attachments);
    }
    return 'STEP=none\n'
        "hint: No KG match. Be honest with the actual query word, don't invent. If a real person, suggest the caregiver add them.";
  }

  // Title first (high precision), then description fallback.
  final byTitle = store.searchMemoriesByTitle(query);
  if (byTitle.isNotEmpty) return _renderMemoriesStep(query, byTitle, attachments);
  final byDescription = store.searchMemoriesByDescription(query);
  if (byDescription.isNotEmpty) {
    return _renderMemoriesStep(query, byDescription, attachments);
  }

  return 'STEP=none';
}

String _renderPeopleStep(
  ZekraStore store,
  String query,
  List<PersonEntity> people,
  ToolAttachmentSink? attachments,
) {
  final snapshot = store.relationGraphSnapshot();
  // Always render a single best match. The disambiguation flow
  // ("Multiple matches for X — which one?") confused both the model and the
  // patient — neither can reliably pick from identical-looking rows. Pick
  // the person with the most face_detections (most enrolled = strongest
  // record); tiebreak by lowest obxId (oldest).
  final sorted = people.toList()
    ..sort((a, b) {
      final byFaces =
          b.faceDetections.length.compareTo(a.faceDetections.length);
      if (byFaces != 0) return byFaces;
      return a.obxId.compareTo(b.obxId);
    });
  final person = sorted.first;
  final relation = describeRelationToSelf(person.uid, snapshot);
  attachments?.add(_buildPersonAttachment(person, relation));
  final memories = (store.memoriesForPerson(person.uid).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt)))
      .take(_maxMemoriesPerPersonCard);
  final lines = <String>[
    'STEP=person',
    'Person: ${person.name} ($relation)',
  ];
  if ((person.description ?? '').isNotEmpty) {
    lines.add('Context: ${person.description}');
  }
  if (memories.isEmpty) {
    lines.add('No shared memories saved yet.');
  } else {
    final m = memories.first;
    final dateBit = m.date != null ? ' (${m.date})' : '';
    lines.add('Latest memory: ${m.title}$dateBit, ${m.description}');
  }
  lines.add(
    "hint: One person matched. Reply with their actual name and "
    "relationship from above in plain language (e.g. 'Sarah is your "
    "daughter.'). If memories are saved, you can mention one warmly. "
    "Keep it short.",
  );
  return lines.join('\n');
}

String _renderMemoriesStep(
  String query,
  List<MemoryEntity> memories,
  ToolAttachmentSink? attachments,
) {
  final hits = memories.take(_maxMemoryKeywordHits).toList();

  if (hits.length == 1) {
    final m = hits.first;
    attachments?.add(MemoryAttachment(
      memoryUid: m.uid,
      memoryTitle: m.title,
      memoryDate: m.date,
      memoryDescription: m.description,
      photoPath: m.photo.target?.filePath,
    ));
    final lines = <String>[
      'STEP=memory',
      'Memory: ${m.title}${m.date != null ? ' (${m.date})' : ''}',
      m.description,
    ];
    final people = m.people.toList();
    if (people.isNotEmpty) {
      final names = people.map((p) => p.name).join(', ');
      lines.add('With: $names');
    }
    lines.add(
      "hint: One memory matched. Share it warmly in 1-2 sentences, title "
      "+ a sentence from the description, plus who was there. Don't recite "
      "the whole description verbatim.",
    );
    return lines.join('\n');
  }

  final lines = <String>[
    'STEP=memory_multiple',
    "Memories matching '$query':",
  ];
  for (final (i, m) in hits.indexed) {
    final dateBit = m.date != null ? ' (${m.date})' : '';
    final names = m.people.map((p) => p.name).toList();
    final withBit = names.isEmpty ? '' : ' [with ${names.join(', ')}]';
    lines.add('  ${i + 1}. ${m.title}$dateBit$withBit');
  }
  lines.add(
    "hint: Several memories match. Offer them as a short list and ask "
    "which one the patient wants to hear about. Don't dump all the "
    "descriptions at once.",
  );
  return lines.join('\n');
}

PersonAttachment _buildPersonAttachment(PersonEntity person, String relation) {
  // Dedupe by photo uid, a person can appear multiple times in a group
  // shot via separate face detections.
  final seen = <String>{};
  final photos = <PhotoEntity>[];
  for (final face in person.faceDetections) {
    final photo = face.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  photos.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
  return PersonAttachment(
    personUid: person.uid,
    personName: person.name,
    personRelation: relation.isEmpty ? null : relation,
    personDescription: (person.description ?? '').isEmpty ? null : person.description,
    photoPaths: photos
        .take(_maxPersonGalleryPhotos)
        .map((p) => p.filePath)
        .toList(growable: false),
  );
}
