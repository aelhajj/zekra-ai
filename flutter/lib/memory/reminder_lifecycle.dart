/// Resume-time cleanup for reminders.
///
/// Lazy decay — same shape as `pruneExpiredNotes`: scan + delete, no
/// scheduler. Kept here (not in [`zekra_store.dart`](../data/zekra_store.dart))
/// because the policy (how old is "old enough"?) is product-level, not
/// storage-level.
library;

import '../data/zekra_store.dart';

/// Completed reminders older than this fall off the roster. The patient
/// view uses `pendingOnly: true` so they're already invisible there;
/// completing the cleanup keeps the box from growing without bound and
/// keeps `listCompletedReminders(since: …)` queries fast.
const _completedKeepFor = Duration(days: 7);

/// Pending medication-category reminders this far past their `triggerAt`
/// are reaped. Two days is past every reasonable late-tap window — by then
/// either the patient logged the dose (the reminder should be marked done
/// at log time, see below) or the day rolled over and a fresh per-dose
/// reminder for the new day exists. Either way the stale one shouldn't
/// keep showing up in `today_summary` "Due today".
const _stalePendingMedKeepFor = Duration(days: 2);

/// Returns the number of reminder rows deleted.
int pruneFinishedReminders(ZekraStore store, {DateTime? now}) {
  final stamp = now ?? DateTime.now();
  var pruned = 0;

  // 1. Completed reminders older than the keep-for window.
  final completedCutoff = stamp.subtract(_completedKeepFor);
  for (final r in store.listCompletedReminders(since: null)) {
    final updated = DateTime.tryParse(r.updatedAt);
    if (updated == null) continue;
    if (updated.isBefore(completedCutoff)) {
      store.deleteReminder(r.uid);
      pruned++;
    }
  }

  // 2. Stale pending medication reminders. The materializer creates one
  //    reminder per dose forward 14 days. Once a dose is more than two
  //    days past and still pending, treat it as a missed dose — log
  //    counts of those somewhere else if you need adherence analytics,
  //    but don't keep nagging the patient about it.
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

