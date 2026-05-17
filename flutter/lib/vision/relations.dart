/// Pure-Dart relationship traversal over an in-memory snapshot of the People
/// graph. Composite relations (son-in-law, niece) are derived here at narrative
/// time; the data layer only stores atomic edges.
library;

import '../models/entities.dart';
import '../models/relation_types.dart';

class RelationGraphSnapshot {
  final Map<String, PersonEntity> peopleByUid;
  final List<RelationshipEntity> relationships;
  final String? selfUid;

  /// Precomputed adjacency maps. Populated once at snapshot construction so
  /// describeRelationToSelf doesn't rescan `relationships` on each query.
  final Map<String, List<String>> parentsByChild;
  final Map<String, List<String>> childrenByParent;
  final Map<String, List<String>> spousesByUid;
  final Map<String, List<String>> siblingsByUid;
  final Map<String, List<RelationshipEntity>> nonKinIncident;

  RelationGraphSnapshot({
    required this.peopleByUid,
    required this.relationships,
    required this.selfUid,
    required this.parentsByChild,
    required this.childrenByParent,
    required this.spousesByUid,
    required this.siblingsByUid,
    required this.nonKinIncident,
  });

  factory RelationGraphSnapshot.from({
    required Iterable<PersonEntity> people,
    required Iterable<RelationshipEntity> relationships,
  }) {
    final byUid = {for (final p in people) p.uid: p};
    final self = byUid.values.where((p) => p.isSelf).firstOrNull;
    final rels = relationships.toList(growable: false);

    final parentsByChild = <String, List<String>>{};
    final childrenByParent = <String, List<String>>{};
    final spousesByUid = <String, List<String>>{};
    final siblingsByUid = <String, List<String>>{};
    final nonKinIncident = <String, List<RelationshipEntity>>{};

    for (final edge in rels) {
      final fromUid = edge.fromPerson.target?.uid;
      final toUid = edge.toPerson.target?.uid;
      if (fromUid == null || toUid == null) continue;
      switch (edge.relationType) {
        case RelationType.parent:
          (parentsByChild[toUid] ??= <String>[]).add(fromUid);
          (childrenByParent[fromUid] ??= <String>[]).add(toUid);
        case RelationType.spouse:
          (spousesByUid[fromUid] ??= <String>[]).add(toUid);
          // Spouse is symmetric and stored both ways; the toUid side will
          // also see its own outgoing edge, so we don't double-add here.
        case RelationType.sibling:
          (siblingsByUid[fromUid] ??= <String>[]).add(toUid);
        default:
          if (RelationType.nonKin.contains(edge.relationType)) {
            (nonKinIncident[fromUid] ??= <RelationshipEntity>[]).add(edge);
            (nonKinIncident[toUid] ??= <RelationshipEntity>[]).add(edge);
          }
      }
    }

    return RelationGraphSnapshot(
      peopleByUid: byUid,
      relationships: rels,
      selfUid: self?.uid,
      parentsByChild: parentsByChild,
      childrenByParent: childrenByParent,
      spousesByUid: spousesByUid,
      siblingsByUid: siblingsByUid,
      nonKinIncident: nonKinIncident,
    );
  }
}

/// Derived single-word label for how [personUid] relates to SELF. Looks up
/// pre-built adjacency maps on [g] — O(degree) per query rather than the prior
/// O(|relationships|) scan. Returns `'family'` for in-graph but unmatched,
/// `'unknown'` if [personUid] or SELF is absent.
String describeRelationToSelf(String personUid, RelationGraphSnapshot g) {
  final selfUid = g.selfUid;
  if (selfUid == null) return 'unknown';
  final person = g.peopleByUid[personUid];
  if (person == null) return 'unknown';
  if (personUid == selfUid) return 'you';

  final gender = person.gender;
  List<String> parents(String uid) => g.parentsByChild[uid] ?? const [];
  List<String> children(String uid) => g.childrenByParent[uid] ?? const [];
  List<String> spouses(String uid) => g.spousesByUid[uid] ?? const [];
  List<String> siblings(String uid) => g.siblingsByUid[uid] ?? const [];

  if (spouses(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'wife', male: 'husband', neutral: 'spouse');
  }
  if (children(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'daughter', male: 'son', neutral: 'child');
  }
  if (parents(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'mother', male: 'father', neutral: 'parent');
  }
  if (siblings(selfUid).contains(personUid)) {
    return _byGender(gender, female: 'sister', male: 'brother', neutral: 'sibling');
  }

  for (final mid in children(selfUid)) {
    if (children(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'granddaughter', male: 'grandson', neutral: 'grandchild');
    }
    if (spouses(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'daughter-in-law',
          male: 'son-in-law',
          neutral: 'child-in-law');
    }
  }
  for (final mid in parents(selfUid)) {
    if (parents(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'grandmother',
          male: 'grandfather',
          neutral: 'grandparent');
    }
    if (spouses(mid).contains(personUid)) {
      // MVP: spouse-of-parent collapses to parent unless already a direct
      // parent of SELF (no step-parent distinction yet).
      if (!parents(selfUid).contains(personUid)) {
        return _byGender(gender,
            female: 'mother', male: 'father', neutral: 'parent');
      }
    }
    if (siblings(mid).contains(personUid)) {
      return _byGender(gender, female: 'aunt', male: 'uncle', neutral: 'aunt/uncle');
    }
  }
  for (final mid in spouses(selfUid)) {
    if (parents(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'mother-in-law',
          male: 'father-in-law',
          neutral: 'parent-in-law');
    }
    if (siblings(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'sister-in-law',
          male: 'brother-in-law',
          neutral: 'sibling-in-law');
    }
  }
  for (final mid in siblings(selfUid)) {
    if (spouses(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'sister-in-law',
          male: 'brother-in-law',
          neutral: 'sibling-in-law');
    }
    if (children(mid).contains(personUid)) {
      return _byGender(gender,
          female: 'niece', male: 'nephew', neutral: 'niece/nephew');
    }
  }

  for (final edge in g.nonKinIncident[selfUid] ?? const <RelationshipEntity>[]) {
    final fromUid = edge.fromPerson.target?.uid;
    final toUid = edge.toPerson.target?.uid;
    if (fromUid == personUid || toUid == personUid) return edge.relationType;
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

/// `"your son-in-law"` or `"your spouse, Omar"` style fragment for the
/// patient-side recognition flow.
String composeNarrativeRelation(String personUid, RelationGraphSnapshot g) {
  final label = describeRelationToSelf(personUid, g);
  if (label == 'you' || label == 'unknown') return label;
  return 'your $label';
}

