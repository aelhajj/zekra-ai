import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/models/entities.dart';
import 'package:zekra/services/med_schedule_materializer.dart';
import 'package:zekra/services/notification_service.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

class _RecordingScheduler implements NotificationScheduler {
  final List<String> scheduled = [];
  final List<String> cancelled = [];

  @override
  Future<void> scheduleReminder(ReminderEntity reminder) async {
    scheduled.add(reminder.uid);
  }

  @override
  Future<void> cancelReminder(String uid) async {
    cancelled.add(uid);
  }

  @override
  Future<void> cancelAll() async {}
}

MedScheduleEntity _scheduleWithTimes(List<String> times, {String uid = 's1'}) {
  return MedScheduleEntity(
    uid: uid,
    medication: 'Donepezil',
    dosage: '10mg',
    timesJson: jsonEncode(times),
  );
}

void main() {
  group('MedScheduleMaterializer', () {
    late TestStoreHandle handle;
    late _RecordingScheduler scheduler;
    late MedScheduleMaterializer materializer;

    setUp(() {
      handle = newTestStore();
      scheduler = _RecordingScheduler();
      materializer = MedScheduleMaterializer(handle.zekra, scheduler);
    });

    tearDown(() => handle.dispose());

    test('produces 28 reminders for 2-doses-per-day over 14 days', () async {
      final schedule = _scheduleWithTimes(['08:00', '20:00']);
      handle.zekra.putMedSchedule(schedule);

      // now = midnight so neither dose has passed today.
      final now = DateTime(2026, 5, 1, 0, 0);
      final result = await materializer.materialize(schedule, now: now);

      expect(result.created, hasLength(28));
      expect(result.success, isTrue);
      expect(scheduler.scheduled, hasLength(28));
      expect(handle.zekra.remindersForMedSchedule('s1'), hasLength(28));
    });

    test('skips doses already in the past for "today"', () async {
      final schedule = _scheduleWithTimes(['08:00', '20:00']);
      handle.zekra.putMedSchedule(schedule);

      // now = 09:00 → today's 08:00 dose is in the past, so we expect
      // 14 days * 2 doses - 1 missed = 27.
      final now = DateTime(2026, 5, 1, 9, 0);
      final result = await materializer.materialize(schedule, now: now);

      expect(result.created, hasLength(27));
    });

    test('is idempotent — second call creates no new reminders', () async {
      final schedule = _scheduleWithTimes(['08:00']);
      handle.zekra.putMedSchedule(schedule);
      final now = DateTime(2026, 5, 1, 0, 0);

      final first = await materializer.materialize(schedule, now: now);
      final second = await materializer.materialize(schedule, now: now);

      expect(first.created, hasLength(14));
      expect(second.created, isEmpty);
      expect(handle.zekra.remindersForMedSchedule('s1'), hasLength(14));
    });

    test('cancelAndDeleteFor removes every reminder for the schedule', () async {
      final schedule = _scheduleWithTimes(['08:00', '20:00']);
      handle.zekra.putMedSchedule(schedule);
      final now = DateTime(2026, 5, 1, 0, 0);
      await materializer.materialize(schedule, now: now);

      await materializer.cancelAndDeleteFor('s1');

      expect(handle.zekra.remindersForMedSchedule('s1'), isEmpty);
      expect(scheduler.cancelled, hasLength(28));
    });

    test('reminders carry medication metadata and link back to the schedule',
        () async {
      final schedule = _scheduleWithTimes(['08:00']);
      handle.zekra.putMedSchedule(schedule);
      final now = DateTime(2026, 5, 1, 0, 0);
      await materializer.materialize(schedule, now: now);

      final reminders = handle.zekra.remindersForMedSchedule('s1');
      expect(reminders.first.title, 'Donepezil');
      expect(reminders.first.content, 'Time to take your 10mg');
      expect(reminders.first.category, 'medication');
      expect(reminders.first.medSchedule.target?.uid, 's1');
    });
  }, skip: objectBoxSkipReason);
}
