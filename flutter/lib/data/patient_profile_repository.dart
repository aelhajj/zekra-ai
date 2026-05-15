import 'package:uuid/uuid.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import 'zekra_store.dart';

// Wraps ObjectBox PatientProfileEntity (singleton row). Used by onboarding,
// caregiver-mode profile editor, and patient-mode greeting/emergency surfaces.
//
// `save` writes the profile and synchronises the SELF [PersonEntity] in a
// single transaction so the People graph's SELF node never drifts from
// `PatientProfileEntity`. See docs/decisions.md § 2026-04-27.

class PatientProfileRepository {
  final ZekraStore store;

  PatientProfileRepository(this.store);

  PatientProfileEntity? get() => store.patientProfileBox.getAll().firstOrNull;

  /// Persists [profile] as the singleton row AND upserts the SELF Person
  /// (`isSelf == true`) mirroring `name` / `preferredName` / `dateOfBirth`.
  /// When `caregiverName` is set, also upserts a caregiver Person row and
  /// writes a `caregiver(SELF, them)` relationship so the People graph
  /// reflects the link without the caregiver having to add themselves.
  /// First save creates the rows; subsequent saves update names in place.
  /// All writes happen in one transaction.
  void save(PatientProfileEntity profile) {
    store.store.runInTransaction(TxMode.write, () {
      final existing = get();
      if (existing != null) {
        profile.obxId = existing.obxId;
      }
      store.patientProfileBox.put(profile);

      final displayName = profile.preferredName.isNotEmpty
          ? profile.preferredName
          : profile.name;
      final selfUid = _upsertSelfPerson(profile, displayName);
      _upsertCaregiverPerson(profile, selfUid, existing);
    });
  }

  /// Returns the SELF Person's uid (creating the row on first save).
  String _upsertSelfPerson(PatientProfileEntity profile, String displayName) {
    final desc = profile.description.trim();
    final selfPerson = store.selfPerson();
    if (selfPerson != null) {
      selfPerson.name = displayName;
      selfPerson.dateOfBirth =
          profile.dateOfBirth.isNotEmpty ? profile.dateOfBirth : null;
      selfPerson.description = desc.isEmpty ? null : desc;
      store.putPerson(selfPerson);
      return selfPerson.uid;
    }
    const uuid = Uuid();
    final created = PersonEntity(
      uid: 'p_self_${uuid.v4().substring(0, 8)}',
      name: displayName,
      isSelf: true,
      dateOfBirth: profile.dateOfBirth.isNotEmpty ? profile.dateOfBirth : null,
      description: desc.isEmpty ? null : desc,
    );
    store.putPerson(created);
    return created.uid;
  }

  /// Caregiver row + `caregiver(SELF, them)` edge. Skipped silently when
  /// `caregiverName` is empty so onboarding can defer this. Tracks the
  /// caregiver Person across saves via the prior `caregiverName` so a
  /// rename updates the existing row instead of orphaning it.
  void _upsertCaregiverPerson(
    PatientProfileEntity profile,
    String selfUid,
    PatientProfileEntity? prior,
  ) {
    final newName = profile.caregiverName.trim();
    if (newName.isEmpty) return;

    // Reuse a prior caregiver Person when this looks like a rename — the
    // previous save's name lookup gives us their uid, and we update in
    // place rather than create a duplicate. The relationship edge
    // outlives the rename via `writeRelationship`'s dedupe.
    final priorName = prior?.caregiverName.trim() ?? '';
    PersonEntity? caregiver;
    if (priorName.isNotEmpty) {
      final candidates = store.findPeopleByName(priorName);
      caregiver = candidates.cast<PersonEntity?>().firstWhere(
            (p) => p?.name.trim().toLowerCase() == priorName.toLowerCase(),
            orElse: () => null,
          );
    }
    caregiver ??= () {
      final candidates = store.findPeopleByName(newName);
      return candidates.cast<PersonEntity?>().firstWhere(
            (p) => p?.name.trim().toLowerCase() == newName.toLowerCase(),
            orElse: () => null,
          );
    }();

    if (caregiver != null) {
      if (caregiver.name != newName) {
        caregiver.name = newName;
        store.putPerson(caregiver);
      }
    } else {
      const uuid = Uuid();
      caregiver = PersonEntity(
        uid: 'p_${uuid.v4().substring(0, 12)}',
        name: newName,
      );
      store.putPerson(caregiver);
    }

    store.writeRelationship(selfUid, caregiver.uid, RelationType.caregiver);

    // The caregiver typically also stands in a kinship/social relation
    // to the patient (daughter, spouse, neighbour…). The onboarding form
    // captures that as a canonical RelationRole key in
    // [emergencyContactRelationship]; reuse it to write the matching
    // canonical edge so the family graph reflects the link without a
    // second "Add relative" trip.
    final role = profile.emergencyContactRelationship.trim();
    if (role.isNotEmpty &&
        role != RelationRole.caregiver &&
        RelationRole.all.contains(role)) {
      final (fromUid, toUid, type) = RelationRole.canonicalize(
        selfUid: selfUid,
        relativeUid: caregiver.uid,
        role: role,
      );
      store.writeRelationship(fromUid, toUid, type);
    }
  }
}
