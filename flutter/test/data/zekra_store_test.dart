import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/models/entities.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('ZekraStore caregiver-dashboard helpers', () {
    late TestStoreHandle handle;

    setUp(() {
      handle = newTestStore();
    });

    tearDown(() => handle.dispose());

    test('listAllSchedules returns active and inactive', () {
      handle.zekra.putMedSchedule(MedScheduleEntity(
        uid: 'med_1', medication: 'Donepezil', dosage: '5 mg',
        timesJson: '["08:00"]',
      ));
      handle.zekra.putMedSchedule(MedScheduleEntity(
        uid: 'med_2', medication: 'Metformin', dosage: '500 mg',
        timesJson: '["20:00"]', active: false,
      ));

      expect(handle.zekra.listActiveSchedules().map((s) => s.uid),
          ['med_1']);
      expect(handle.zekra.listAllSchedules().map((s) => s.uid).toSet(),
          {'med_1', 'med_2'});
    });

    test('deleteMedSchedule removes the row by uid', () {
      handle.zekra.putMedSchedule(MedScheduleEntity(
        uid: 'med_1', medication: 'Donepezil', dosage: '5 mg',
        timesJson: '["08:00"]',
      ));
      expect(handle.zekra.listAllSchedules(), hasLength(1));

      handle.zekra.deleteMedSchedule('med_1');

      expect(handle.zekra.listAllSchedules(), isEmpty);
    });

    test('listMedLogs filters by since', () {
      final schedule = MedScheduleEntity(
        uid: 'med_1', medication: 'Donepezil', dosage: '5 mg',
        timesJson: '["08:00"]',
      );
      handle.zekra.putMedSchedule(schedule);
      final now = DateTime.now();
      handle.zekra.putMedLog(
        MedLogEntity(
          uid: 'log_old',
          takenAt: now.subtract(const Duration(days: 14)).toIso8601String(),
          confirmedBy: 'patient',
        ),
        schedule: schedule,
      );
      handle.zekra.putMedLog(
        MedLogEntity(
          uid: 'log_recent',
          takenAt: now.subtract(const Duration(days: 2)).toIso8601String(),
          confirmedBy: 'patient',
        ),
        schedule: schedule,
      );

      final since = now.subtract(const Duration(days: 7));
      final recent = handle.zekra.listMedLogs(since: since);

      expect(recent.map((l) => l.uid), ['log_recent']);
    });

    test('listMedLogs without since returns all', () {
      final schedule = MedScheduleEntity(
        uid: 'med_1', medication: 'Donepezil', dosage: '5 mg',
        timesJson: '["08:00"]',
      );
      handle.zekra.putMedSchedule(schedule);
      handle.zekra.putMedLog(
        MedLogEntity(
          uid: 'log_a',
          takenAt: DateTime(2025).toIso8601String(),
          confirmedBy: 'patient',
        ),
        schedule: schedule,
      );
      handle.zekra.putMedLog(
        MedLogEntity(
          uid: 'log_b',
          takenAt: DateTime(2026).toIso8601String(),
          confirmedBy: 'patient',
        ),
        schedule: schedule,
      );

      expect(handle.zekra.listMedLogs(), hasLength(2));
    });

    test('listCompletedReminders ignores pending and stale rows', () {
      final now = DateTime.now();
      final since = now.subtract(const Duration(days: 7));

      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem_pending', title: 'Take walk',
        updatedAt: now.toIso8601String(),
      ));
      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem_done_recent', title: 'Doctor', done: true,
        updatedAt: now.subtract(const Duration(days: 1)).toIso8601String(),
      ));
      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem_done_stale', title: 'Old todo', done: true,
        updatedAt: now.subtract(const Duration(days: 30)).toIso8601String(),
      ));

      final completed = handle.zekra.listCompletedReminders(since: since);

      expect(completed.map((r) => r.uid), ['rem_done_recent']);
    });

    test('listCompletedReminders without since returns every done row', () {
      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem_done_a', title: 'A', done: true,
      ));
      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem_done_b', title: 'B', done: true,
      ));
      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem_pending', title: 'C',
      ));

      final completed = handle.zekra.listCompletedReminders();

      expect(completed.map((r) => r.uid).toSet(),
          {'rem_done_a', 'rem_done_b'});
    });
  }, skip: objectBoxSkipReason);
}
