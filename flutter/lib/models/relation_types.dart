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

  /// Types capped at one row per anchor (you have at most one current
  /// spouse, one primary caregiver). Writes of these types must first clear
  /// any prior row of the same type incident to the anchor. Other types
  /// (parent — up to two; sibling/child/friend/etc — many) stay multi.
  static const singletonFor = {spouse, caregiver};
}

/// UI roles the caregiver picks when adding a person from the patient's
/// (SELF's) perspective. Adds [child] as a sugar — `child(self, other)` is
/// not stored, it's the inverse of `parent(other, self)`. The store stays
/// atomic; only the picker speaks both directions.
abstract final class RelationRole {
  static const parent = 'parent';
  static const child = 'child';
  static const spouse = 'spouse';
  static const sibling = 'sibling';
  static const doctor = 'doctor';
  static const friend = 'friend';
  static const neighbor = 'neighbor';
  static const caregiver = 'caregiver';

  static const all = {
    parent,
    child,
    spouse,
    sibling,
    doctor,
    friend,
    neighbor,
    caregiver,
  };

  /// Friendly labels for the role-picker UI.
  static String label(String role) => switch (role) {
        parent => 'Parent',
        child => 'Child',
        spouse => 'Spouse',
        sibling => 'Sibling',
        doctor => 'Doctor',
        friend => 'Friend',
        neighbor => 'Neighbor',
        caregiver => 'Caregiver',
        _ => role,
      };

  /// Translate a [role] picked relative to SELF into the canonical
  /// `(fromUid, toUid, RelationType)` triple to pass to
  /// [ZekraStore.writeRelationship]. `child` flips direction so we never
  /// store a non-canonical edge.
  static (String fromUid, String toUid, String type) canonicalize({
    required String selfUid,
    required String relativeUid,
    required String role,
  }) {
    switch (role) {
      case parent:
        return (relativeUid, selfUid, RelationType.parent);
      case child:
        return (selfUid, relativeUid, RelationType.parent);
      case spouse:
        return (selfUid, relativeUid, RelationType.spouse);
      case sibling:
        return (selfUid, relativeUid, RelationType.sibling);
      case doctor:
      case friend:
      case neighbor:
      case caregiver:
        return (selfUid, relativeUid, role);
      default:
        throw ArgumentError.value(role, 'role', 'unknown RelationRole');
    }
  }

  /// Map common free-text relationship terms to a canonical role. Returns
  /// null for unrecognised input — caller decides whether to surface a
  /// picker or skip the relationship altogether. Lower-cases internally,
  /// so callers can pass the user's raw text. Strips a leading "my " so
  /// "my doctor" / "my best friend" resolve.
  static String? fromAlias(String input) {
    var lower = input.trim().toLowerCase();
    if (lower.startsWith('my ')) lower = lower.substring(3);
    return switch (lower) {
      'mom' ||
      'mum' ||
      'mama' ||
      'mother' ||
      'maman' ||
      'maa' ||
      'dad' ||
      'papa' ||
      'father' ||
      'père' ||
      'baba' ||
      'parents' =>
        parent,
      'son' ||
      'daughter' ||
      'kid' ||
      'child' ||
      'children' ||
      'kids' ||
      'sons' ||
      'daughters' =>
        child,
      'husband' ||
      'wife' ||
      'partner' ||
      'spouse' ||
      'mari' ||
      'femme' =>
        spouse,
      'brother' ||
      'sister' ||
      'bro' ||
      'sis' ||
      'sibling' ||
      'siblings' ||
      'brothers' ||
      'sisters' =>
        sibling,
      'doc' ||
      'doctor' ||
      'physician' ||
      'gp' ||
      'specialist' ||
      'cardiologist' ||
      'neurologist' ||
      'doctors' =>
        doctor,
      'friend' ||
      'best friend' ||
      'lifelong friend' ||
      'buddy' ||
      'pal' ||
      'mate' ||
      'friends' =>
        friend,
      'neighbor' ||
      'neighbour' ||
      'neighbors' ||
      'neighbours' =>
        neighbor,
      'caregiver' ||
      'carer' ||
      'aide' ||
      'helper' ||
      'home aide' ||
      'home helper' ||
      'home health aide' ||
      'nurse' ||
      'lady who comes' =>
        caregiver,
      _ => null,
    };
  }

  /// Returns `'male' | 'female' | null` when the alias is gender-specific
  /// (brother, sister, mom, dad, son, daughter, husband, wife). Used to
  /// narrow [findPeopleByRelationToSelf] results so "my brother" never
  /// surfaces sisters and vice versa. Null = no gender constraint.
  static String? genderHintFromAlias(String input) {
    var lower = input.trim().toLowerCase();
    if (lower.startsWith('my ')) lower = lower.substring(3);
    return switch (lower) {
      'mom' || 'mum' || 'mama' || 'mother' || 'maman' || 'maa' ||
      'daughter' || 'daughters' ||
      'wife' || 'femme' ||
      'sister' || 'sis' || 'sisters' =>
        'female',
      'dad' || 'papa' || 'father' || 'père' || 'baba' ||
      'son' || 'sons' ||
      'husband' || 'mari' ||
      'brother' || 'bro' || 'brothers' =>
        'male',
      _ => null,
    };
  }
}
