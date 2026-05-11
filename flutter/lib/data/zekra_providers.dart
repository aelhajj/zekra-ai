import 'package:async/async.dart';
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

final allMedSchedulesProvider =
    StreamProvider.autoDispose<List<MedScheduleEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return store.medScheduleBox
      .query()
      .watch(triggerImmediately: true)
      .map((q) => q.find());
});

final activeMedSchedulesProvider =
    StreamProvider.autoDispose<List<MedScheduleEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return store.medScheduleBox
      .query(MedScheduleEntity_.active.equals(true))
      .watch(triggerImmediately: true)
      .map((q) => q.find());
});

final allRemindersProvider =
    StreamProvider.autoDispose<List<ReminderEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return store.reminderBox
      .query()
      .watch(triggerImmediately: true)
      .map((q) => q.find());
});

final pendingRemindersProvider =
    StreamProvider.autoDispose<List<ReminderEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return store.reminderBox
      .query(ReminderEntity_.done.equals(false))
      .watch(triggerImmediately: true)
      .map((q) => q.find());
});

final allMemoriesProvider =
    StreamProvider.autoDispose<List<MemoryEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return store.memoryBox
      .query()
      .watch(triggerImmediately: true)
      .map((q) => q.find());
});

final allEventsProvider =
    StreamProvider.autoDispose<List<EventEntity>>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return store.eventBox
      .query()
      .watch(triggerImmediately: true)
      .map((q) => q.find());
});

/// Snapshot of the People graph that re-emits whenever any Person or
/// Relationship row changes. Lets `PeopleGraphScreen` and `PersonSheet`
/// rebuild automatically after add/edit/delete, instead of relying on
/// post-pop `setState` hacks.
final relationGraphSnapshotProvider =
    StreamProvider.autoDispose<RelationGraphSnapshot>((ref) {
  final store = ref.watch(zekraStoreProvider);
  return StreamGroup.merge([
    store.personBox.query().watch(triggerImmediately: true),
    store.relationshipBox.query().watch(),
  ]).map((_) => store.relationGraphSnapshot());
});
