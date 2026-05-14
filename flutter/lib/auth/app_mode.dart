import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/patient_profile_repository.dart';
import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'biometric_service.dart';
import 'settings_repository.dart';

// State machine for the dual-mode shell. See docs/decisions.md § 2026-04-26.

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
    if (biometricEnabled) {
      _settings.setBiometricEnabled(true);
    }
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
    // Reconcile the SELF PersonEntity with the canonical PatientProfileEntity
    // on every load. PatientProfile owns name / preferredName / DOB /
    // description; SELF Person mirrors them. Direct writes to SELF on the
    // People-hub form (pre-2026-05-13) bypassed the repo and left stale
    // values behind — re-running save here heals the divergence in place.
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

// ─── Biometric service + availability ────────────────────────────────────────

final biometricServiceProvider = Provider<BiometricService>((ref) {
  return BiometricService();
});

final biometricAvailableProvider = FutureProvider<bool>((ref) {
  return ref.read(biometricServiceProvider).isAvailable();
});
