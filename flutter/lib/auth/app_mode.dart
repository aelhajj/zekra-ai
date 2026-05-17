import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/patient_profile_repository.dart';
import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'biometric_service.dart';
import 'settings_repository.dart';

enum AppMode { onboarding, patient, caregiver }

class AppModeController extends Notifier<AppMode> {
  late final SettingsRepository _settings;
  late final PatientProfileRepository _profile;

  @override
  AppMode build() {
    final store = ref.read(zekraStoreProvider);
    _settings = SettingsRepository(store);
    _profile = PatientProfileRepository(store);

    final settings = _settings.get();
    final profile = _profile.get();
    final firstLaunch = settings == null ||
        settings.pinHash.isEmpty ||
        profile == null;
    return firstLaunch ? AppMode.onboarding : AppMode.patient;
  }

  PinAttemptOutcome enterCaregiverMode(String pin, {DateTime? now}) {
    final outcome = _settings.verifyPin(pin, now: now);
    if (outcome is PinAttemptSuccess) {
      state = AppMode.caregiver;
    }
    return outcome;
  }

  /// Bypasses PIN — used by the biometric path after `local_auth` succeeds.
  void enterCaregiverModeViaBiometric() {
    state = AppMode.caregiver;
  }

  void returnToPatientMode() {
    state = AppMode.patient;
  }

  void completeOnboarding({
    required PatientProfileEntity profile,
    required String pin,
    bool biometricEnabled = false,
  }) {
    ref.read(patientProfileProvider.notifier).save(profile);
    _settings.setPin(pin);
    // Always pass through so a re-onboard can disable biometrics, not just
    // enable them.
    _settings.setBiometricEnabled(biometricEnabled);
    state = AppMode.patient;
  }
}

final appModeProvider =
    NotifierProvider<AppModeController, AppMode>(AppModeController.new);

// ─── Patient profile ─────────────────────────────────────────────────────────

class PatientProfileController extends Notifier<PatientProfileEntity?> {
  late final PatientProfileRepository _repo;

  @override
  PatientProfileEntity? build() {
    _repo = PatientProfileRepository(ref.read(zekraStoreProvider));
    final profile = _repo.get();
    // Re-run save on load to reconcile SELF PersonEntity (mirror) with the
    // canonical PatientProfileEntity, healing any divergence from direct writes.
    if (profile != null) _repo.save(profile);
    return _repo.get();
  }

  void save(PatientProfileEntity profile) {
    _repo.save(profile);
    state = _repo.get();
  }
}

final patientProfileProvider =
    NotifierProvider<PatientProfileController, PatientProfileEntity?>(
        PatientProfileController.new);

final biometricServiceProvider = Provider<BiometricService>((ref) {
  return BiometricService();
});

final biometricAvailableProvider = FutureProvider<bool>((ref) {
  return ref.read(biometricServiceProvider).isAvailable();
});
