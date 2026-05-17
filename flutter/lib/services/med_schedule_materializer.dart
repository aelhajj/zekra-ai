import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'notification_service.dart';

final medScheduleMaterializerProvider = Provider<MedScheduleMaterializer>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return MedScheduleMaterializer(store, NotificationService.instance);
});

class MaterializeResult {
  final List<String> created;
  final int planned;

  /// Non-null when the loop bailed early — typically Android's 500-alarm cap
  /// or revoked SCHEDULE_EXACT_ALARM. Stored reminders past this point won't
  /// fire until the next resume top-up.
  final ReminderScheduleException? stopReason;

  MaterializeResult({
    required this.created,
    required this.planned,
    this.stopReason,
  });

  bool get success => stopReason == null;

  String? summary() {
    if (success) return null;
    return 'Scheduled ${created.length} of $planned reminders — '
        '${stopReason!.message}';
  }
}

/// Idempotent — re-running with the same `now` is a no-op, so the app-resume
/// topup is cheap. Required so a dose can't be scheduled twice and fire twice.
class MedScheduleMaterializer {
  final ZekraStore store;
  final NotificationScheduler scheduler;

  MedScheduleMaterializer(this.store, this.scheduler);

  Future<MaterializeResult> materialize(
    MedScheduleEntity schedule, {
    Duration horizon = const Duration(days: 14),
    DateTime? now,
  }) async {
    final base = now ?? DateTime.now();
    final created = <String>[];
    var planned = 0;
    ReminderScheduleException? stopReason;

    // Half-open horizon anchored to midnight: `[startOfToday, startOfToday +
    // horizon)`. A 14-day horizon yields 14 calendar iterations regardless of
    // base's wall-clock time. `!isAfter(end)` would loop the 15th day; using
    // base.add(horizon) when base is mid-day would also loop the 15th by
    // straddling midnight.
    var date = DateTime(base.year, base.month, base.day);
    final end = date.add(horizon);
    outer:
    while (date.isBefore(end)) {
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
        planned += 1;
        try {
          await scheduler.scheduleReminder(reminder);
          created.add(uid);
        } on ReminderTriggerInPast {
          // TZ conversion edge case — `dt.isBefore(base)` above checks local
          // wall time but the scheduler converts to tz.local. Drop the row
          // we just stored and move on.
          try {
            store.deleteReminder(uid);
          } catch (deleteErr) {
            debugPrint(
              'med_schedule_materializer: deleteReminder($uid) failed after '
              'past-trigger reject: $deleteErr',
            );
          }
          planned -= 1;
        } on ReminderOsScheduleFailed catch (e) {
          // Android 500-alarm cap or revoked SCHEDULE_EXACT_ALARM. Stop the
          // loop so we don't burn through the rest of the horizon silently
          // — the caregiver UI surfaces "scheduled X of Y" to the user.
          stopReason = e;
          break outer;
        }
      }
      date = date.add(const Duration(days: 1));
    }
    return MaterializeResult(
      created: created,
      planned: planned,
      stopReason: stopReason,
    );
  }

  /// Cancel + delete before re-materializing after a schedule edit — avoids
  /// stale reminders firing for a dose the caregiver just changed.
  Future<void> cancelAndDeleteFor(String scheduleUid) async {
    final reminders = store.remindersForMedSchedule(scheduleUid);
    for (final reminder in reminders) {
      await scheduler.cancelReminder(reminder.uid);
      store.deleteReminder(reminder.uid);
    }
  }
}
