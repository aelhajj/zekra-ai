import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/relations.dart';

/// Cap on people listed when fuzzy match is ambiguous — long lists overwhelm
/// the patient and the model.
const int _maxAmbiguousPeopleSurfaced = 3;

/// Cap on memories included alongside a single-person card. We only need
/// 1-2 to give the model enough material to weave warmly without dumping.
const int _maxMemoriesPerPersonCard = 3;

/// Cap on memory hits for keyword search before the dispatcher asks the
/// model to disambiguate.
const int _maxMemoryKeywordHits = 5;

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
String tellMeAbout(ZekraStore store, String query) {
  if (query.isEmpty) {
    return 'I need a name or topic to look up. Tell me who or what you mean.';
  }

  // 1. Exact name match — highest precision; the patient said a real name.
  final byName = store.findPeopleByName(query);
  if (byName.isNotEmpty) return _renderPeopleStep(store, query, byName);

  // 2. Relation / kinship alias — "my doctor", "Mom", "best friend".
  final role = RelationRole.fromAlias(query);
  if (role != null) {
    final byRelation = store.findPeopleByRelationToSelf(role);
    if (byRelation.isNotEmpty) return _renderPeopleStep(store, query, byRelation);
    return 'STEP=none';
  }

  // 3. Memory keyword search — title first (high precision), then description.
  final byTitle = store.searchMemoriesByTitle(query);
  if (byTitle.isNotEmpty) return _renderMemoriesStep(query, byTitle);
  final byDescription = store.searchMemoriesByDescription(query);
  if (byDescription.isNotEmpty) return _renderMemoriesStep(query, byDescription);

  return 'STEP=none';
}

String _renderPeopleStep(
  ZekraStore store,
  String query,
  List<PersonEntity> people,
) {
  final snapshot = store.relationGraphSnapshot();

  if (people.length == 1) {
    final person = people.first;
    final relation = describeRelationToSelf(person.uid, snapshot);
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
  return lines.join('\n');
}

String _renderMemoriesStep(String query, List<MemoryEntity> memories) {
  final hits = memories.take(_maxMemoryKeywordHits).toList();

  if (hits.length == 1) {
    final m = hits.first;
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
  return lines.join('\n');
}
