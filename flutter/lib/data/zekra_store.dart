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
  /// Each `removeAll` runs as an independent write — wrapping them in a single
  /// txn rolls back the whole reset if any downstream snapshot read throws on
  /// the intermediate state.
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
