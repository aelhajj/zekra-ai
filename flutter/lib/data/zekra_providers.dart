import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/entities.dart';
import '../objectbox.g.dart';
import '../vision/relations.dart';
import 'zekra_store.dart';

/// Reactive ObjectBox query streams. Each provider wraps a `Box.query().watch()`
/// so screens auto-rebuild when the underlying box changes — no more
/// `setState({})`-after-pop guesswork.
///
/// `triggerImmediately: true` emits the current snapshot on subscribe so the
/// consumer never sees an indeterminate loading state. ObjectBox's
/// `QueryBuilder.watch()` manages the underlying Query's lifetime; we don't
/// need explicit `.close()` calls.
///
/// **Why these are NOT `.autoDispose`**: the providers describe singleton
/// app state (everything in the patient's ObjectBox store). The dual-mode
/// shell tears whole subtrees down on every patient↔caregiver switch via
/// `AnimatedSwitcher`. With `.autoDispose`, the stream was disposed and
/// re-created across each transition. A new subscriber gets `AsyncValue
/// .loading` first, then the trigger-immediately emit a tick later — which
/// shows up as a stale-looking frame on the way back to the patient home
/// after a caregiver-side edit. Keeping the streams alive means every
/// consumer always reads the most recent value and a write made in
/// caregiver mode lands on the patient home instantly when it next builds.
/// The 7 long-lived ObjectBox watchers cost a few KB of RSS — well under
/// the budget for a singleton-cache.

/// Helper: subscribe to ObjectBox's entityChanges (broadcast) and push a
/// fresh query result into a controller every time any of [watchedTypes]
/// changes. The controller is broadcast so Riverpod can subscribe/
/// unsubscribe without dropping events.
///
/// **Why not `box.query().watch(triggerImmediately: true)` and why not
/// `async*` over `entityChanges`**: the first is a single-subscriber stream
/// whose subscription pauses with the consumer, and the second uses
/// `await for` which also pauses when the async generator's consumer
/// pauses — broadcast streams drop events to paused subscribers. Either
/// way, writes that happen while today_tab is offscreen (e.g. agent's
/// chat-driven `box.put` while the user is in the chat tab) get dropped
/// on the floor and never reach the home tab until app restart.
/// Verified 2026-05-13 with a probe that logged `OBX: entityChanges
/// fired for types=ReminderEntity` but `pendingRemindersProvider emit`
/// never ran for the same write.
///
/// Using `listen` + an explicit broadcast `StreamController` keeps a
/// permanent active subscription to `entityChanges` for the life of the
/// provider, snapshots into the controller on every relevant change, and
/// hands Riverpod a true broadcast stream that survives pause/resume.
Stream<T> _watchEntities<T>(
  ZekraStore store,
  Set<Type> watchedTypes,
  T Function() snapshot,
) {
  final controller = StreamController<T>.broadcast();
  late final StreamSubscription<List<Type>> subscription;
  controller.onListen = () {
    // First subscriber: seed with the current snapshot so widgets get an
    // immediate value on first build.
    controller.add(snapshot());
  };
  subscription = store.store.entityChanges.listen((types) {
    if (controller.isClosed) return;
    final match = types.any(watchedTypes.contains);
    debugPrint(
      'zekra_providers: entityChanges types=$types watching=$watchedTypes '
      'match=$match hasListener=${controller.hasListener}',
    );
    if (match) {
      controller.add(snapshot());
    }
  });
  controller.onCancel = () async {
    // The Riverpod provider can be re-listened to later — keep the
    // subscription alive until the controller itself is closed (which
    // happens when the provider is finally disposed).
  };
  // Tie the entityChanges subscription's lifetime to the controller so we
  // don't leak listeners across hot reload / provider disposal.
  controller.done.then((_) => subscription.cancel());
  return controller.stream;
}

final allMedSchedulesProvider =
    StreamProvider<List<MedScheduleEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {MedScheduleEntity},
    () => store.medScheduleBox.getAll(),
  );
});

final activeMedSchedulesProvider =
    StreamProvider<List<MedScheduleEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {MedScheduleEntity},
    () => store.medScheduleBox
        .query(MedScheduleEntity_.active.equals(true))
        .build()
        .find(),
  );
});

final allRemindersProvider =
    StreamProvider<List<ReminderEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {ReminderEntity},
    () => store.reminderBox.getAll(),
  );
});

final pendingRemindersProvider =
    StreamProvider<List<ReminderEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {ReminderEntity},
    () => store.reminderBox
        .query(ReminderEntity_.done.equals(false))
        .build()
        .find(),
  );
});

/// Collapse pending medication reminders so each [MedScheduleEntity] shows up
/// at most once — the per-dose reminders generated for a single prescription
/// would otherwise stack into a long list of identical entries that the
/// caregiver reads as duplicates ("Take Vyvanse" × 7). Non-medication
/// reminders pass through untouched; medication reminders without a linked
/// schedule (legacy / freeform) pass through too. Used by the care-plan list
/// AND the caregiver home stat card so both surfaces report the same number.
List<ReminderEntity> dedupePendingMedicationReminders(
    List<ReminderEntity> reminders) {
  final seen = <String>{};
  final result = <ReminderEntity>[];
  for (final reminder in reminders) {
    final scheduleUid = reminder.medSchedule.target?.uid;
    if (reminder.category == 'medication' && scheduleUid != null) {
      if (!seen.add(scheduleUid)) continue;
    }
    result.add(reminder);
  }
  return result;
}

final allMemoriesProvider =
    StreamProvider<List<MemoryEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {MemoryEntity},
    () => store.memoryBox.getAll(),
  );
});

final allEventsProvider =
    StreamProvider<List<EventEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {EventEntity},
    () => store.eventBox.getAll(),
  );
});

/// Re-emits every time a dose is logged. `today_tab` reads dose state
/// per-schedule via `_store.logsForSchedule` inside `build` — a one-shot
/// read that doesn't update reactively when `log_dose_taken` writes a new
/// MedLog. Watching this provider alongside `activeMedSchedulesProvider`
/// forces the tab to rebuild whenever ANY log row changes, so the
/// "Taken/Upcoming/Overdue" badge flips immediately after an agent-driven
/// dose log instead of needing a manual refresh or app restart.
///
/// The emitted value is the raw log list — consumers usually don't use it
/// directly (they re-query per schedule), they just need the watch tick.
final allMedLogsProvider =
    StreamProvider<List<MedLogEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {MedLogEntity},
    () => store.medLogBox.getAll(),
  );
});

/// Snapshot of the People graph that re-emits whenever any Person or
/// Relationship row changes. Lets `PeopleGraphScreen` and `PersonSheet`
/// rebuild automatically after add/edit/delete, instead of relying on
/// post-pop `setState` hacks.
final relationGraphSnapshotProvider =
    StreamProvider<RelationGraphSnapshot>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return _watchEntities(
    store,
    {PersonEntity, RelationshipEntity},
    () => store.relationGraphSnapshot(),
  );
});
