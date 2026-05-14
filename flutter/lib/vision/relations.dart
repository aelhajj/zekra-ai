/// Pure-Dart relationship traversal over an in-memory snapshot of the
/// People graph. No ObjectBox imports — `relations_test.dart` constructs a
/// [RelationGraphSnapshot] directly from literal entities.
///
/// Composite relations (son-in-law, granddaughter, niece) are derived here
/// at narrative time. The data layer only stores atomic edges; traversal is
/// the single source of truth for "how is X related to me?". No LLM.
library;

import '../models/entities.dart';
import '../models/relation_types.dart';

/// Frozen view of the People graph. Pass to [describeRelationToSelf] /
/// [composeNarrativeRelation]. Build via [ZekraStore.relationGraphSnapshot].
class RelationGraphSnapshot {
  final Map<String, PersonEntity> peopleByUid;
  final List<RelationshipEntity> relationships;
  final String? selfUid;

  RelationGraphSnapshot({
    required this.peopleByUid,
    required this.relationships,
    required this.selfUid,
  });

  /// Convenience builder from raw entity lists. Resolves the SELF uid from
  /// `isSelf == true`.
  factory RelationGraphSnapshot.from({
    required Iterable<PersonEntity> people,
    required Iterable<RelationshipEntity> relationships,
  }) {
    final byUid = {for (final p in people) p.uid: p};
    final self = byUid.values.where((p) => p.isSelf).firstOrNull;
    return RelationGraphSnapshot(
      peopleByUid: byUid,
      relationships: relationships.toList(growable: false),
      selfUid: self?.uid,
    );
  }
}

/// Derived single-word label describing how [personUid] relates to the
/// SELF Person. Uses BFS up to depth 2 over atomic [RelationType.kinship]
/// edges, plus a flat scan of non-kin tags incident to SELF.
///
/// Returns `'family'` if the person is in the graph but no traversal pattern
/// matches, and `'unknown'` if [personUid] or SELF is absent.
String describeRelationToSelf(String personUid, RelationGraphSnapshot g) {
  final selfUid = g.selfUid;
  if (selfUid == null) return 'unknown';
  final person = g.peopleByUid[personUid];
  if (person == null) return 'unknown';
  if (personUid == selfUid) return 'you';

  final view = _GraphView(g);
  final gender = person.gender;

  // Depth-1 kinship from SELF.
  if (view.spousesOf(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'wife', male: 'husband', neutral: 'spouse');
  }
  if (view.childrenOf(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'daughter', male: 'son', neutral: 'child');
  }
  if (view.parentsOf(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'mother', male: 'father', neutral: 'parent');
  }
  if (view.siblingsOf(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'sister', male: 'brother', neutral: 'sibling');
  }

  // Depth-2 kinship from SELF.
  for (final mid in view.childrenOf(selfUid)) {
    if (view.childrenOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'granddaughter', male: 'grandson', neutral: 'grandchild');
    }
    if (view.spousesOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'daughter-in-law',
          male: 'son-in-law',
          neutral: 'child-in-law');
    }
  }
  for (final mid in view.parentsOf(selfUid)) {
    if (view.parentsOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'grandmother',
          male: 'grandfather',
          neutral: 'grandparent');
    }
    if (view.spousesOf(mid).contains(personUid)) {
      // Step-parent territory in real life; for MVP we treat the spouse of a
      // parent as a parent unless they're already SELF's parent directly.
      if (!view.parentsOf(selfUid).contains(personUid)) {
        return _byGender(gender,
            female: 'mother', male: 'father', neutral: 'parent');
      }
    }
    if (view.siblingsOf(mid).contains(personUid)) {
      return _byGender(gender, female: 'aunt', male: 'uncle', neutral: 'aunt/uncle');
    }
  }
  for (final mid in view.spousesOf(selfUid)) {
    if (view.parentsOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'mother-in-law',
          male: 'father-in-law',
          neutral: 'parent-in-law');
    }
    if (view.siblingsOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'sister-in-law',
          male: 'brother-in-law',
          neutral: 'sibling-in-law');
    }
  }
  for (final mid in view.siblingsOf(selfUid)) {
    if (view.spousesOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'sister-in-law',
          male: 'brother-in-law',
          neutral: 'sibling-in-law');
    }
    if (view.childrenOf(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'niece', male: 'nephew', neutral: 'niece/nephew');
    }
  }

  // Non-kin: flat tag stored on either direction of the SELF↔person edge.
  for (final edge in g.relationships) {
    if (!RelationType.nonKin.contains(edge.relationType)) continue;
    final fromUid = edge.fromPerson.target?.uid;
    final toUid = edge.toPerson.target?.uid;
    final touchesSelf = fromUid == selfUid || toUid == selfUid;
    final touchesPerson = fromUid == personUid || toUid == personUid;
    if (touchesSelf && touchesPerson) return edge.relationType;
  }

  return 'family';
}

String _byGender(
  String? gender, {
  required String female,
  required String male,
  required String neutral,
}) {
  switch (gender) {
    case 'female':
      return female;
    case 'male':
      return male;
    default:
      return neutral;
  }
}

/// Narrative wrapper: `"your son-in-law"` or `"your spouse, Omar"` style
/// fragment. Used by the patient-side "Who's with me?" recognition flow
/// (Phase 6) so the agent always says "your X" rather than just the name.
String composeNarrativeRelation(String personUid, RelationGraphSnapshot g) {
  final label = describeRelationToSelf(personUid, g);
  if (label == 'you' || label == 'unknown') return label;
  return 'your $label';
}

// ─── Internal: typed views over the snapshot ─────────────────────────────────

class _GraphView {
  final RelationGraphSnapshot g;
  _GraphView(this.g);

  Iterable<String> spousesOf(String uid) => _peers(uid, RelationType.spouse, symmetric: true);
  Iterable<String> siblingsOf(String uid) => _peers(uid, RelationType.sibling, symmetric: true);

  /// `parent(X, person)` rows.
  Iterable<String> parentsOf(String uid) sync* {
    for (final edge in g.relationships) {
      if (edge.relationType != RelationType.parent) continue;
      if (edge.toPerson.target?.uid != uid) continue;
      final fromUid = edge.fromPerson.target?.uid;
      if (fromUid != null) yield fromUid;
    }
  }

  /// `parent(person, X)` rows. Child direction is derived, never stored.
  Iterable<String> childrenOf(String uid) sync* {
    for (final edge in g.relationships) {
      if (edge.relationType != RelationType.parent) continue;
      if (edge.fromPerson.target?.uid != uid) continue;
      final toUid = edge.toPerson.target?.uid;
      if (toUid != null) yield toUid;
    }
  }

  Iterable<String> _peers(String uid, String type, {required bool symmetric}) sync* {
    for (final edge in g.relationships) {
      if (edge.relationType != type) continue;
      final fromUid = edge.fromPerson.target?.uid;
      final toUid = edge.toPerson.target?.uid;
      if (fromUid == uid && toUid != null) yield toUid;
      if (symmetric && toUid == uid && fromUid != null) yield fromUid;
    }
  }
}
