import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/auth/app_mode.dart';
import 'package:zekra/auth/settings_repository.dart';
import 'package:zekra/data/zekra_store.dart';
import 'package:zekra/models/entities.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('AppModeController', () {
    late TestStoreHandle handle;
    late ProviderContainer container;

    setUp(() {
      handle = newTestStore();
      container = ProviderContainer(overrides: [
        zekraStoreProvider.overrideWithValue(handle.zekra),
      ]);
    });

    tearDown(() {
      container.dispose();
      handle.dispose();
    });

    test('starts in onboarding when no settings or profile exist', () {
      expect(container.read(appModeProvider), AppMode.onboarding);
    });

    test('completeOnboarding writes both entities and switches to patient', () {
      container.read(appModeProvider.notifier).completeOnboarding(
            profile: PatientProfileEntity(
              name: 'Mary',
              preferredName: 'Mom',
            ),
            pin: '1234',
          );
      expect(container.read(appModeProvider), AppMode.patient);
      expect(container.read(patientProfileProvider)?.name, 'Mary');
      expect(handle.zekra.settingsBox.count(), 1);
    });

    test('enterCaregiverMode succeeds with the right PIN and switches state',
        () {
      container.read(appModeProvider.notifier).completeOnboarding(
            profile: PatientProfileEntity(name: 'Mary'),
            pin: '1234',
          );
      final outcome = container
          .read(appModeProvider.notifier)
          .enterCaregiverMode('1234');
      expect(outcome, isA<PinAttemptSuccess>());
      expect(container.read(appModeProvider), AppMode.caregiver);
    });

    test('enterCaregiverMode keeps state on wrong PIN and reports remaining',
        () {
      container.read(appModeProvider.notifier).completeOnboarding(
            profile: PatientProfileEntity(name: 'Mary'),
            pin: '1234',
          );
      final outcome = container
          .read(appModeProvider.notifier)
          .enterCaregiverMode('0000');
      expect(outcome, isA<PinAttemptWrong>());
      expect((outcome as PinAttemptWrong).remainingBeforeLockout, 4);
      expect(container.read(appModeProvider), AppMode.patient);
    });

    test('returnToPatientMode hands back from caregiver state', () {
      container.read(appModeProvider.notifier).completeOnboarding(
            profile: PatientProfileEntity(name: 'Mary'),
            pin: '1234',
          );
      container.read(appModeProvider.notifier).enterCaregiverMode('1234');
      container.read(appModeProvider.notifier).returnToPatientMode();
      expect(container.read(appModeProvider), AppMode.patient);
    });

    test('a fresh container after onboarding boots into patient mode', () {
      // Onboard in container A.
      final containerA = ProviderContainer(overrides: [
        zekraStoreProvider.overrideWithValue(handle.zekra),
      ]);
      containerA.read(appModeProvider.notifier).completeOnboarding(
            profile: PatientProfileEntity(name: 'Mary'),
            pin: '1234',
          );
      containerA.dispose();

      // Container B reads the same store — should skip onboarding.
      final containerB = ProviderContainer(overrides: [
        zekraStoreProvider.overrideWithValue(handle.zekra),
      ]);
      expect(containerB.read(appModeProvider), AppMode.patient);
      containerB.dispose();
    });
  }, skip: objectBoxSkipReason);
}
