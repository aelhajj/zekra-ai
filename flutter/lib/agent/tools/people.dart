import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/relations.dart';
import '../tool_attachments.dart';

/// Cap on people listed when fuzzy match is ambiguous — long lists overwhelm
/// the patient and the model.
const int _maxAmbiguousPeopleSurfaced = 3;

/// Cap on memories included alongside a single-person card. We only need
/// 1-2 to give the model enough material to weave warmly without dumping.
const int _maxMemoriesPerPersonCard = 3;

/// Cap on memory hits for keyword search before the dispatcher asks the
/// model to disambiguate.
const int _maxMemoryKeywordHits = 5;

/// Cap on photos surfaced in the person gallery attachment. A patient with
/// 40 family snapshots of one daughter doesn't need all 40 in a chat
/// thumbnail strip — the cap keeps the bubble layout and the ObjectBox
/// scan bounded.
const int _maxPersonGalleryPhotos = 12;

/// `tell_me_about` — resolve [query] cascade-style: name → relation alias →
/// kinship → memory keyword → none. Returns a STEP-tagged result tailored to
/// each branch:
///   - STEP=person, single: card + recent memories
///   - STEP=person_multiple: name list with one-line context
///   - STEP=memory, single: memory + connected people
///   - STEP=memory_multiple: titles + dates + people
///   - STEP=none: honest hedge
///
/// The dispatcher does the classification deterministically; the model just
/// passes the patient's phrase through. This keeps tool-selection simple for
/// the small fine-tuned LM and makes the resolution unit-testable.
String tellMeAbout(
  ZekraStore store,
  String query, {
  ToolAttachmentSink? attachments,
}) {
  if (query.isEmpty) {
    return 'I need a name or topic to look up. Tell me who or what you mean.';
  }

  // 1. Exact name match — highest precision; the patient said a real name.
  final byName = store.findPeopleByName(query);
  if (byName.isNotEmpty) {
    return _renderPeopleStep(store, query, byName, attachments);
  }

  // 2. Relation / kinship alias — "my doctor", "Mom", "best friend".
  final role = RelationRole.fromAlias(query);
  if (role != null) {
    final byRelation = store.findPeopleByRelationToSelf(role);
    if (byRelation.isNotEmpty) {
      return _renderPeopleStep(store, query, byRelation, attachments);
    }
    return 'STEP=none\n'
        "hint: Nothing in the family graph or memories matches that query. "
        "Be honest — 'I'm sorry, I don't have anything about <name>' / "
        "'I don't have a memory of that.' Don't invent a relationship or a "
        "story. If it sounds like a real person, suggest the caregiver "
        "could add them so you remember next time.";
  }

  // 3. Memory keyword search — title first (high precision), then description.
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
      "hint: One person matched. Reply with their name and relationship "
      "in plain language — '<Name> is your <relation>.' If memories are "
      "saved, you can mention one warmly. Keep it short.",
    );
    return lines.join('\n');
  }

  // Multiple matches — list + ask which.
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

/// Resolve [person]'s photo gallery for the chat-side attachment. Walks the
/// face-detection backlinks, dedupes by photo uid (a person can appear
/// multiple times in a group shot via separate detections), sorts newest
/// first by `uploadedAt`, and caps to [_maxPersonGalleryPhotos]. [relation]
/// is the same already-resolved relation label the card-text branch shows
/// — pre-computed by the caller so we don't re-walk the graph here.
PersonAttachment _buildPersonAttachment(PersonEntity person, String relation) {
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
