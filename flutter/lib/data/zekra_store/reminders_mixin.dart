// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin RemindersMixin on _ZekraStoreBoxes {
  int putReminder(ReminderEntity reminder) {
    final id = reminderBox.put(reminder);
    debugPrint('zekra_store: putReminder uid=${reminder.uid} '
        'title="${reminder.title}" triggerAt=${reminder.triggerAt} '
        'category=${reminder.category} done=${reminder.done} → obxId=$id');
    return id;
  }

  ReminderEntity? getReminderByUid(String uid) =>
      reminderBox.query(ReminderEntity_.uid.equals(uid)).build().findFirst();

  List<ReminderEntity> listReminders({bool pendingOnly = false}) {
    if (!pendingOnly) return reminderBox.getAll();
    return reminderBox.query(ReminderEntity_.done.equals(false)).build().find();
  }

  /// Flip to done. Pass [scheduler] to cancel the local notification — a
  /// closed reminder firing later is a confidence-erosion bug for AD
  /// patients. Bare path (no scheduler) is kept for tests + prune sweep.
  Future<void> markReminderDone(
    String uid, {
    NotificationScheduler? scheduler,
  }) async {
    final reminder = getReminderByUid(uid);
    if (reminder == null) {
      debugPrint('zekra_store: markReminderDone uid=$uid → NOT FOUND');
      return;
    }
    reminder.done = true;
    reminder.updatedAt = DateTime.now().toIso8601String();
    reminderBox.put(reminder);
    debugPrint('zekra_store: markReminderDone uid=$uid '
        'title="${reminder.title}" → done=true');
    if (scheduler != null) await scheduler.cancelReminder(uid);
  }

  void deleteReminder(String uid) {
    final reminder = getReminderByUid(uid);
    if (reminder != null) reminderBox.remove(reminder.obxId);
  }

  /// [since] filters on `updatedAt` — that's when `markReminderDone` stamps.
  List<ReminderEntity> listCompletedReminders({DateTime? since}) {
    if (since == null) {
      return reminderBox.query(ReminderEntity_.done.equals(true)).build().find();
    }
    return reminderBox
        .query(ReminderEntity_.done.equals(true) &
               ReminderEntity_.updatedAt.greaterOrEqual(since.toIso8601String()))
        .build()
        .find();
  }
}
