import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'notification_service.dart';

/// Singleton materializer wired to the global [NotificationService] and the
/// store from [zekraStoreProvider]. The caregiver Meds screen + the
/// app-resume topup in `ZekraShell` both read through this so they share one
/// instance instead of building it per tap.
final medScheduleMaterializerProvider = Provider<MedScheduleMaterializer>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return MedScheduleMaterializer(store, NotificationService.instance);
});

/// Generates and schedules per-dose reminders for a [MedScheduleEntity] over
/// a rolling horizon. Idempotent — running it twice with the same `now` is a
/// no-op, so the app-resume topup is cheap.
class MedScheduleMaterializer {
  final ZekraStore store;
  final NotificationScheduler scheduler;

  MedScheduleMaterializer(this.store, this.scheduler);

  /// Spawn missing reminders for [schedule] from [now] up to [horizon] later.
  /// Returns the list of newly-created reminder uids (useful for tests).
  Future<List<String>> materialize(
    MedScheduleEntity schedule, {
    Duration horizon = const Duration(days: 14),
    DateTime? now,
  }) async {
    final base = now ?? DateTime.now();
    final end = base.add(horizon);
    final created = <String>[];

    var date = DateTime(base.year, base.month, base.day);
    while (!date.isAfter(end)) {
      for (final timeStr in schedule.times) {
        final parts = timeStr.split(':');
        if (parts.length != 2) continue;
        final hour = int.tryParse(parts[0]);
        final minute = int.tryParse(parts[1]);
        if (hour == null || minute == null) continue;

        final dt = DateTime(date.year, date.month, date.day, hour, minute);
        if (dt.isBefore(base)) continue;

        final uid = '${schedule.uid}:${dt.toIso8601String()}';
        if (store.getReminderByUid(uid) != null) continue;

        final reminder = ReminderEntity(
          uid: uid,
          title: schedule.medication,
          content: 'Time to take your ${schedule.dosage}',
          triggerAt: dt.toIso8601String(),
          category: 'medication',
        );
        reminder.medSchedule.target = schedule;
        store.putReminder(reminder);
        await scheduler.scheduleReminder(reminder);
        created.add(uid);
      }
      date = date.add(const Duration(days: 1));
    }
    return created;
  }

  /// Cancel and delete all reminders linked to [scheduleUid]. Used before
  /// re-materializing after a MedSchedule edit.
  Future<void> cancelAndDeleteFor(String scheduleUid) async {
    final reminders = store.remindersForMedSchedule(scheduleUid);
    for (final reminder in reminders) {
      await scheduler.cancelReminder(reminder.uid);
      store.deleteReminder(reminder.uid);
    }
  }
}
