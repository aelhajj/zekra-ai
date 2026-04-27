import '../models/entities.dart';
import 'zekra_store.dart';

// Wraps ObjectBox PatientProfileEntity (singleton row). Used by onboarding,
// caregiver-mode profile editor, and patient-mode greeting/emergency surfaces.

class PatientProfileRepository {
  final ZekraStore store;

  PatientProfileRepository(this.store);

  PatientProfileEntity? get() => store.patientProfileBox.getAll().firstOrNull;

  /// Persists [profile] as the single row. If a row already exists, replaces
  /// it (carrying over its obxId so ObjectBox treats it as an update).
  void save(PatientProfileEntity profile) {
    final existing = get();
    if (existing != null) {
      profile.obxId = existing.obxId;
    }
    store.patientProfileBox.put(profile);
  }
}
