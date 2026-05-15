library;

import '../data/zekra_store.dart';

const _completedKeepFor = Duration(days: 7);

/// Pending medication reminders this far past `triggerAt` are reaped — by then
/// either the dose was logged or the day has rolled over with a fresh reminder.
const _stalePendingMedKeepFor = Duration(days: 2);

int pruneFinishedReminders(ZekraStore store, {DateTime? now}) {
  final stamp = now ?? DateTime.now();
  var pruned = 0;

  final completedCutoff = stamp.subtract(_completedKeepFor);
  for (final r in store.listCompletedReminders(since: null)) {
    final updated = DateTime.tryParse(r.updatedAt);
    if (updated == null) continue;
    if (updated.isBefore(completedCutoff)) {
      store.deleteReminder(r.uid);
      pruned++;
    }
  }

  final medCutoff = stamp.subtract(_stalePendingMedKeepFor);
  for (final r in store.listReminders(pendingOnly: true)) {
    if (r.category != 'medication') continue;
    final triggerAt = r.triggerAt;
    if (triggerAt == null) continue;
    final dt = DateTime.tryParse(triggerAt);
    if (dt == null) continue;
    if (dt.isBefore(medCutoff)) {
      store.deleteReminder(r.uid);
      pruned++;
    }
  }

  return pruned;
}
