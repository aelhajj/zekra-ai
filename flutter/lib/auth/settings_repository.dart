import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'pin_hash.dart';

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

  SettingsEntity? get() {
    final query = store.settingsBox.query().build();
    try {
      return query.findFirst();
    } finally {
      query.close();
    }
  }

  SettingsEntity getOrCreate() {
    final existing = get();
    if (existing != null) return existing;
    final fresh = SettingsEntity();
    store.settingsBox.put(fresh);
    return fresh;
  }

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
    final settings = getOrCreate();
    settings.speakRepliesEnabled = enabled;
    store.settingsBox.put(settings);
  }

  /// Default ON: TTS is opt-out, not opt-in (patients benefit more from audio).
  bool get speakRepliesEnabled => get()?.speakRepliesEnabled ?? true;

  PinAttemptOutcome verifyPin(String pin, {DateTime? now}) {
    final settings = get();
    if (settings == null || settings.pinHash.isEmpty) {
      return const PinAttemptWrong(lockoutThreshold);
    }

    final clock = now ?? DateTime.now();

    // Early-exit BEFORE mutating so we don't persist a no-op put on a
    // still-active lockout window.
    final lockoutUntilMs = settings.lockoutUntilMs;
    if (lockoutUntilMs != null) {
      final until = DateTime.fromMillisecondsSinceEpoch(lockoutUntilMs);
      if (clock.isBefore(until)) {
        return PinAttemptLockedOut(until);
      }
      // Window expired — clear the lockout, fall through to verify.
      settings.lockoutUntilMs = null;
      settings.failedAttempts = 0;
    }

    final PinAttemptOutcome outcome;
    final candidate = hashPin(pin, settings.pinSalt);
    if (candidate == settings.pinHash) {
      settings.failedAttempts = 0;
      settings.lockoutUntilMs = null;
      outcome = const PinAttemptSuccess();
    } else {
      settings.failedAttempts += 1;
      if (settings.failedAttempts >= lockoutThreshold) {
        final until =
            clock.add(const Duration(seconds: lockoutDurationSeconds));
        settings.lockoutUntilMs = until.millisecondsSinceEpoch;
        outcome = PinAttemptLockedOut(until);
      } else {
        outcome = PinAttemptWrong(lockoutThreshold - settings.failedAttempts);
      }
    }

    store.settingsBox.put(settings);
    return outcome;
  }
}
