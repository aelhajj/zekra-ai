import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'pin_hash.dart';

// Wraps ObjectBox SettingsEntity (singleton row). Centralises PIN verification,
// lockout, and biometric-flag toggling so the StateNotifier and tests don't
// touch boxes directly.

const lockoutThreshold = 5;
const lockoutDurationSeconds = 30;

sealed class PinAttemptOutcome {
  const PinAttemptOutcome();
}

class PinAttemptSuccess extends PinAttemptOutcome {
  const PinAttemptSuccess();
}

class PinAttemptWrong extends PinAttemptOutcome {
  final int remainingBeforeLockout;
  const PinAttemptWrong(this.remainingBeforeLockout);
}

class PinAttemptLockedOut extends PinAttemptOutcome {
  final DateTime until;
  const PinAttemptLockedOut(this.until);
}

class SettingsRepository {
  final ZekraStore store;

  SettingsRepository(this.store);

  SettingsEntity? get() => store.settingsBox.getAll().firstOrNull;

  /// Reads or creates the singleton row. Used during onboarding completion.
  SettingsEntity getOrCreate() {
    final existing = get();
    if (existing != null) return existing;
    final fresh = SettingsEntity();
    store.settingsBox.put(fresh);
    return fresh;
  }

  /// Sets a fresh PIN (during onboarding or change-PIN). Resets attempt state.
  void setPin(String pin) {
    final settings = getOrCreate();
    final salt = generateSalt();
    settings
      ..pinSalt = salt
      ..pinHash = hashPin(pin, salt)
      ..failedAttempts = 0
      ..lockoutUntilMs = null;
    store.settingsBox.put(settings);
  }

  void setBiometricEnabled(bool enabled) {
    final settings = getOrCreate();
    settings.biometricEnabled = enabled;
    store.settingsBox.put(settings);
  }

  void setSpeakRepliesEnabled(bool enabled) {
    // TODO: persist via SettingsEntity.speakRepliesEnabled once the
    // ObjectBox schema is regenerated. The field add was reverted in
    // this session because `dart run build_runner build` fails on macOS
    // (libGemmaModelConstraintProvider.dylib headerpad), so writing the
    // setting to disk is no-op for now. In-memory only.
    _speakRepliesEnabledCache = enabled;
  }

  bool get speakRepliesEnabled => _speakRepliesEnabledCache;
  // Default ON: replies are read aloud out of the box. Patients with
  // Alzheimer's get more benefit from the audio than the screen, so the
  // affordance is opt-out rather than opt-in. Toggling persists for the
  // current process only (see setSpeakRepliesEnabled TODO).
  bool _speakRepliesEnabledCache = true;

  PinAttemptOutcome verifyPin(String pin, {DateTime? now}) {
    final settings = get();
    if (settings == null || settings.pinHash.isEmpty) {
      // No PIN set — should never reach this from caregiver entry, but be
      // explicit so onboarding can short-circuit.
      return const PinAttemptWrong(lockoutThreshold);
    }

    final clock = now ?? DateTime.now();
    final lockoutUntilMs = settings.lockoutUntilMs;
    if (lockoutUntilMs != null) {
      final until = DateTime.fromMillisecondsSinceEpoch(lockoutUntilMs);
      if (clock.isBefore(until)) {
        return PinAttemptLockedOut(until);
      }
      // Lockout expired — clear it so a fresh attempt starts fresh.
      settings.lockoutUntilMs = null;
      settings.failedAttempts = 0;
    }

    final candidate = hashPin(pin, settings.pinSalt);
    if (candidate == settings.pinHash) {
      settings.failedAttempts = 0;
      settings.lockoutUntilMs = null;
      store.settingsBox.put(settings);
      return const PinAttemptSuccess();
    }

    settings.failedAttempts += 1;
    if (settings.failedAttempts >= lockoutThreshold) {
      final until = clock.add(const Duration(seconds: lockoutDurationSeconds));
      settings.lockoutUntilMs = until.millisecondsSinceEpoch;
      store.settingsBox.put(settings);
      return PinAttemptLockedOut(until);
    }

    store.settingsBox.put(settings);
    return PinAttemptWrong(lockoutThreshold - settings.failedAttempts);
  }
}
