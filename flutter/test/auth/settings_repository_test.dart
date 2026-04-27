import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/auth/settings_repository.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('SettingsRepository', () {
    late TestStoreHandle handle;
    late SettingsRepository repo;

    setUp(() {
      handle = newTestStore();
      repo = SettingsRepository(handle.zekra);
    });

    tearDown(() => handle.dispose());

    test('get returns null on first launch', () {
      expect(repo.get(), isNull);
    });

    test('setPin creates a singleton row with hash + salt', () {
      repo.setPin('1234');
      final row = repo.get();
      expect(row, isNotNull);
      expect(row!.pinHash, isNotEmpty);
      expect(row.pinSalt, isNotEmpty);
      expect(row.failedAttempts, 0);
      expect(row.lockoutUntilMs, isNull);
    });

    test('verifyPin returns success for the correct pin', () {
      repo.setPin('1234');
      expect(repo.verifyPin('1234'), isA<PinAttemptSuccess>());
    });

    test('verifyPin returns wrong with decreasing remaining attempts', () {
      repo.setPin('1234');
      final attempt1 = repo.verifyPin('0000') as PinAttemptWrong;
      expect(attempt1.remainingBeforeLockout, 4);
      final attempt2 = repo.verifyPin('0000') as PinAttemptWrong;
      expect(attempt2.remainingBeforeLockout, 3);
    });

    test('verifyPin locks out after 5 wrong attempts', () {
      repo.setPin('1234');
      for (var i = 0; i < 4; i++) {
        expect(repo.verifyPin('0000'), isA<PinAttemptWrong>());
      }
      final fifth = repo.verifyPin('0000');
      expect(fifth, isA<PinAttemptLockedOut>());
      final until = (fifth as PinAttemptLockedOut).until;
      expect(until.isAfter(DateTime.now()), isTrue);
    });

    test('a successful pin clears failed-attempt state', () {
      repo.setPin('1234');
      repo.verifyPin('0000');
      repo.verifyPin('0000');
      repo.verifyPin('1234');
      final after = repo.get()!;
      expect(after.failedAttempts, 0);
      expect(after.lockoutUntilMs, isNull);
    });

    test('lockout window expires and lets a fresh attempt through', () {
      final now = DateTime(2026, 1, 1, 12, 0, 0);
      repo.setPin('1234');
      for (var i = 0; i < 5; i++) {
        repo.verifyPin('0000', now: now);
      }
      // While locked, even the right PIN is rejected.
      expect(
        repo.verifyPin('1234', now: now.add(const Duration(seconds: 5))),
        isA<PinAttemptLockedOut>(),
      );
      // After the lockout expires, the right PIN succeeds.
      expect(
        repo.verifyPin('1234', now: now.add(const Duration(seconds: 60))),
        isA<PinAttemptSuccess>(),
      );
    });

    test('setPin rotates salt and resets attempt state', () {
      repo.setPin('1234');
      final firstSalt = repo.get()!.pinSalt;
      repo.verifyPin('0000');
      repo.setPin('5678');
      final after = repo.get()!;
      expect(after.pinSalt, isNot(firstSalt));
      expect(after.failedAttempts, 0);
      expect(repo.verifyPin('5678'), isA<PinAttemptSuccess>());
    });
  }, skip: objectBoxSkipReason);
}
