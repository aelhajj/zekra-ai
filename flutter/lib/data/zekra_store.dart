import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import '../services/notification_service.dart';
import '../vision/relations.dart';

part 'zekra_store/people_mixin.dart';
part 'zekra_store/memories_mixin.dart';
part 'zekra_store/reminders_mixin.dart';
part 'zekra_store/meds_mixin.dart';
part 'zekra_store/places_mixin.dart';
part 'zekra_store/photos_mixin.dart';
part 'zekra_store/faces_mixin.dart';
part 'zekra_store/notes_events_mixin.dart';

final zekraStoreProvider = Provider<ZekraStore>((ref) {
  throw UnimplementedError(
    'zekraStoreProvider must be overridden via ProviderScope.overrides',
  );
});

class _ZekraStoreBoxes {
  final Store store;

  _ZekraStoreBoxes(this.store);

  Box<PersonEntity> get personBox => store.box<PersonEntity>();
  Box<PhotoEntity> get photoBox => store.box<PhotoEntity>();
  Box<FaceDetectionEntity> get faceBox => store.box<FaceDetectionEntity>();
  Box<MemoryEntity> get memoryBox => store.box<MemoryEntity>();
  Box<EventEntity> get eventBox => store.box<EventEntity>();
  Box<ReminderEntity> get reminderBox => store.box<ReminderEntity>();
  Box<NoteEntity> get noteBox => store.box<NoteEntity>();
  Box<MedScheduleEntity> get medScheduleBox => store.box<MedScheduleEntity>();
  Box<MedLogEntity> get medLogBox => store.box<MedLogEntity>();
  Box<RelationshipEntity> get relationshipBox => store.box<RelationshipEntity>();
  Box<SettingsEntity> get settingsBox => store.box<SettingsEntity>();
  Box<PatientProfileEntity> get patientProfileBox => store.box<PatientProfileEntity>();
  Box<PlaceEntity> get placeBox => store.box<PlaceEntity>();
}

class ZekraStore extends _ZekraStoreBoxes
    with
        PeopleMixin,
        MemoriesMixin,
        RemindersMixin,
        MedsMixin,
        PlacesMixin,
        PhotosMixin,
        FacesMixin,
        NotesEventsMixin {
  ZekraStore(super.store);

  /// Wipe every ObjectBox row. The downloaded Gemma `.litertlm` and ArcFace
  /// `.onnx` live outside ObjectBox and are untouched.
  ///
  /// Bundling all 13 `removeAll`s in a single write txn (c55a24d) regressed
  /// reset on-device — entityChanges fires once at commit with the union of
  /// touched types, and at least one downstream snapshot read threw on the
  /// intermediate state, rolling the whole txn back so nothing actually
  /// cleared. Keep them as independent writes (the pre-c55a24d shape) — it
  /// worked and the cost is just N commits instead of 1.
  void wipeAll() {
    personBox.removeAll();
    photoBox.removeAll();
    faceBox.removeAll();
    memoryBox.removeAll();
    eventBox.removeAll();
    reminderBox.removeAll();
    noteBox.removeAll();
    medScheduleBox.removeAll();
    medLogBox.removeAll();
    relationshipBox.removeAll();
    settingsBox.removeAll();
    patientProfileBox.removeAll();
    placeBox.removeAll();
  }

  void close() => store.close();
}
