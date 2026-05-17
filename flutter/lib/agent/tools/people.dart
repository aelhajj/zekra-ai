import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/relations.dart';
import '../tool_attachments.dart';

const int _maxAmbiguousPeopleSurfaced = 3;
const int _maxMemoriesPerPersonCard = 3;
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
    // Recoverable failure — chat_flow.dart picks up `needs_query` from
    // _recoverableFailureSteps and forces a clarifying-question retry.
    return 'STEP=needs_query\n'
        "hint: The patient didn't name anyone or anything to look up. Ask "
        "warmly — 'Who or what would you like to remember about?' / "
        "'Tell me a name and I'll see what I have.' Don't pretend you "
        "searched. Don't pick a name yourself.";
  }

  final byName = store.findPeopleByName(query);
  if (byName.isNotEmpty) {
    return _renderPeopleStep(store, query, byName, attachments);
  }

  final role = RelationRole.fromAlias(query);
  if (role != null) {
    final byRelation = store.findPeopleByRelationToSelf(role);
    if (byRelation.isNotEmpty) {
      return _renderPeopleStep(store, query, byRelation, attachments);
    }
    return 'STEP=none\n'
        "hint: Nothing in the family graph or memories matches that query. "
        "Use the actual query word in your reply (e.g. 'I don't have "
        "anything about Patricia' — replace Patricia with whatever the "
        "query was; don't print the literal word 'name'). Be honest, don't "
        "invent a relationship or a story. If it sounds like a real person, "
        "suggest the caregiver could add them so you remember next time.";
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

  if (people.length == 1) {
    final person = people.first;
    final relation = describeRelationToSelf(person.uid, snapshot);
    attachments?.add(_buildPersonAttachment(person, relation));
    final memories = store
        .memoriesForPerson(person.uid)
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
      lines.add('Recent memories:');
      for (final (i, m) in memories.indexed) {
        final dateBit = m.date != null ? ' (${m.date})' : '';
        lines.add('  ${i + 1}. ${m.title}$dateBit — ${m.description}');
      }
    }
    lines.add(
      "hint: One person matched. Reply with their actual name and "
      "relationship from above in plain language (e.g. 'Sarah is your "
      "daughter.'). Don't print the literal words 'Name' or 'relation'. "
      "If memories are saved, you can mention one warmly. Keep it short.",
    );
    return lines.join('\n');
  }

  final lines = <String>[
    'STEP=person_multiple',
    "Multiple matches for '$query':",
  ];
  for (final (i, person) in people.take(_maxAmbiguousPeopleSurfaced).indexed) {
    final relation = describeRelationToSelf(person.uid, snapshot);
    final descRaw = person.description ?? '';
    final desc = descRaw.isNotEmpty ? ' — $descRaw' : '';
    lines.add('  ${i + 1}. ${person.name} ($relation)$desc');
  }
  lines.add(
    "hint: Several people match. Ask the patient which one they meant — "
    "name them gently with their relationships. Don't pick arbitrarily.",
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
      "hint: One memory matched. Share it warmly in 1-2 sentences — title "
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
  // Dedupe by photo uid — a person can appear multiple times in a group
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
