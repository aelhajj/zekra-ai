import 'package:uuid/uuid.dart';

import '../models/entities.dart';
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
  /// First save creates the SELF row; subsequent saves update it in place.
  /// Both writes happen in one transaction.
  void save(PatientProfileEntity profile) {
    store.store.runInTransaction(TxMode.write, () {
      final existing = get();
      if (existing != null) {
        profile.obxId = existing.obxId;
      }
      store.patientProfileBox.put(profile);

      final selfPerson = store.selfPerson();
      final displayName = profile.preferredName.isNotEmpty
          ? profile.preferredName
          : profile.name;
      if (selfPerson == null) {
        const uuid = Uuid();
        store.putPerson(PersonEntity(
          uid: 'p_self_${uuid.v4().substring(0, 8)}',
          name: displayName,
          isSelf: true,
          dateOfBirth: profile.dateOfBirth.isNotEmpty ? profile.dateOfBirth : null,
        ));
      } else {
        selfPerson.name = displayName;
        selfPerson.dateOfBirth =
            profile.dateOfBirth.isNotEmpty ? profile.dateOfBirth : null;
        store.putPerson(selfPerson);
      }
    });
  }
}
