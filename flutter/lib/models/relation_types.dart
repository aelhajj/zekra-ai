/// Closed vocabulary for [RelationshipEntity.relationType].
///
/// Atomic edges: [parent] / [spouse] / [sibling]. The `child` direction is
/// derived at query time by reading [parent] rows with `from`/`to` swapped —
/// never stored. Non-kin tags are flat ([doctor], [friend], [neighbor],
/// [caregiver]).
///
/// Composite relations (son-in-law, granddaughter, niece) are derived at
/// narrative time via [describeRelationToSelf] in `vision/relations.dart`.
abstract final class RelationType {
  static const parent = 'parent';
  static const spouse = 'spouse';
  static const sibling = 'sibling';

  static const doctor = 'doctor';
  static const friend = 'friend';
  static const neighbor = 'neighbor';
  static const caregiver = 'caregiver';

  /// Atomic kinship types — the three traversed by [describeRelationToSelf].
  static const kinship = {parent, spouse, sibling};

  /// Symmetric types — `writeRelationship` stores both directions; delete
  /// removes both. Asymmetric types ([parent], non-kin) store one row.
  static const symmetric = {spouse, sibling};

  /// Flat non-kin tags rendered in the social cluster, not the kin tree.
  static const nonKin = {doctor, friend, neighbor, caregiver};

  /// Closed vocabulary — every accepted [RelationshipEntity.relationType].
  static const all = {
    parent,
    spouse,
    sibling,
    doctor,
    friend,
    neighbor,
    caregiver,
  };
}
