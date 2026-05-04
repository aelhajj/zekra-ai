import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/entities.dart';
import '../objectbox.g.dart';

/// Riverpod handle on the singleton [ZekraStore]. Override in `main()` after
/// the ObjectBox `Store` is opened. Tests override with an in-memory store.
final zekraStoreProvider = Provider<ZekraStore>((ref) {
  throw UnimplementedError(
    'zekraStoreProvider must be overridden via ProviderScope.overrides',
  );
});

/// Typed wrapper over ObjectBox — replaces the Python GraphStore.
///
/// All entity access goes through this class. Agent tools, memory CRUD,
/// and vision search call these methods instead of touching boxes directly.
class ZekraStore {
  final Store store;

  ZekraStore(this.store);

  // ─── Boxes (lazy, cached by ObjectBox) ───────────────────────────────────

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

  // ─── Person ──────────────────────────────────────────────────────────────

  int putPerson(PersonEntity person) => personBox.put(person);

  PersonEntity? getPersonByUid(String uid) =>
      personBox.query(PersonEntity_.uid.equals(uid)).build().findFirst();

  PersonEntity getPersonOrThrow(String uid) {
    final person = getPersonByUid(uid);
    if (person == null) throw StateError('Person not found: $uid');
    return person;
  }

  List<PersonEntity> listPeople() => personBox.getAll();

  List<PersonEntity> findPeopleByName(String name) =>
      personBox.query(PersonEntity_.name.contains(name, caseSensitive: false)).build().find();

  void deletePerson(String uid) {
    final person = getPersonByUid(uid);
    if (person != null) personBox.remove(person.obxId);
  }

  // ─── Photo ───────────────────────────────────────────────────────────────

  int putPhoto(PhotoEntity photo) => photoBox.put(photo);

  PhotoEntity? getPhotoByUid(String uid) =>
      photoBox.query(PhotoEntity_.uid.equals(uid)).build().findFirst();

  List<PhotoEntity> listPhotos() => photoBox.getAll();

  void deletePhoto(String uid) {
    final photo = getPhotoByUid(uid);
    if (photo != null) photoBox.remove(photo.obxId);
  }

  // ─── FaceDetection ───────────────────────────────────────────────────────

  int putFaceDetection(FaceDetectionEntity face) => faceBox.put(face);

  FaceDetectionEntity? getFaceByUid(String uid) =>
      faceBox.query(FaceDetectionEntity_.uid.equals(uid)).build().findFirst();

  /// HNSW nearest-neighbor search on face embeddings.
  /// Returns faces with scores, filtered to only labeled faces (have a person link).
  List<ObjectWithScore<FaceDetectionEntity>> searchFaces(
    List<double> queryEmbedding, {
    int topK = 3,
    bool labeledOnly = true,
  }) {
    final query = faceBox
        .query(FaceDetectionEntity_.embedding.nearestNeighborsF32(queryEmbedding, topK))
        .build();
    final results = query.findWithScores();
    query.close();

    if (!labeledOnly) return results;

    // Filter to faces that have an OF_PERSON link (person.targetId != 0).
    return results.where((r) => r.object.person.targetId != 0).toList();
  }

  /// All face detections for a given photo.
  List<FaceDetectionEntity> facesForPhoto(String photoUid) {
    final photo = getPhotoByUid(photoUid);
    if (photo == null) return [];
    return photo.faces.toList();
  }

  void deleteFace(int obxId) => faceBox.remove(obxId);

  // ─── Memory ──────────────────────────────────────────────────────────────

  int putMemory(MemoryEntity memory) => memoryBox.put(memory);

  MemoryEntity? getMemoryByUid(String uid) =>
      memoryBox.query(MemoryEntity_.uid.equals(uid)).build().findFirst();

  List<MemoryEntity> listMemories() => memoryBox.getAll();

  /// Memories linked to a specific person.
  List<MemoryEntity> memoriesForPerson(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    return person.memories.toList();
  }

  void deleteMemory(String uid) {
    final memory = getMemoryByUid(uid);
    if (memory != null) memoryBox.remove(memory.obxId);
  }

  // ─── Event ───────────────────────────────────────────────────────────────

  int putEvent(EventEntity event) => eventBox.put(event);

  EventEntity? getEventByUid(String uid) =>
      eventBox.query(EventEntity_.uid.equals(uid)).build().findFirst();

  List<EventEntity> listEvents() => eventBox.getAll();

  List<EventEntity> eventsForPerson(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    return person.events.toList();
  }

  void deleteEvent(String uid) {
    final event = getEventByUid(uid);
    if (event != null) eventBox.remove(event.obxId);
  }

  // ─── Reminder ────────────────────────────────────────────────────────────

  int putReminder(ReminderEntity reminder) => reminderBox.put(reminder);

  ReminderEntity? getReminderByUid(String uid) =>
      reminderBox.query(ReminderEntity_.uid.equals(uid)).build().findFirst();

  List<ReminderEntity> listReminders({bool pendingOnly = false}) {
    if (!pendingOnly) return reminderBox.getAll();
    return reminderBox.query(ReminderEntity_.done.equals(false)).build().find();
  }

  void markReminderDone(String uid) {
    final reminder = getReminderByUid(uid);
    if (reminder == null) return;
    reminder.done = true;
    reminder.updatedAt = DateTime.now().toIso8601String();
    reminderBox.put(reminder);
  }

  void deleteReminder(String uid) {
    final reminder = getReminderByUid(uid);
    if (reminder != null) reminderBox.remove(reminder.obxId);
  }

  List<ReminderEntity> remindersForMedSchedule(String scheduleUid) {
    final schedule = getMedScheduleByUid(scheduleUid);
    if (schedule == null) return [];
    return schedule.reminders.toList();
  }

  // ─── Note ────────────────────────────────────────────────────────────────

  int putNote(NoteEntity note) => noteBox.put(note);

  List<NoteEntity> notesByTopic(String topic) =>
      noteBox.query(NoteEntity_.topic.equals(topic)).build().find();

  List<NoteEntity> listNotes() => noteBox.getAll();

  void deleteNote(int obxId) => noteBox.remove(obxId);

  // ─── MedSchedule ─────────────────────────────────────────────────────────

  int putMedSchedule(MedScheduleEntity schedule) => medScheduleBox.put(schedule);

  MedScheduleEntity? getMedScheduleByUid(String uid) =>
      medScheduleBox.query(MedScheduleEntity_.uid.equals(uid)).build().findFirst();

  List<MedScheduleEntity> listActiveSchedules() =>
      medScheduleBox.query(MedScheduleEntity_.active.equals(true)).build().find();

  /// All schedules — both active and inactive. Caregiver UI needs the full
  /// list to reactivate paused regimens; patient `today_tab` and the
  /// app-resume materializer top-up only need [listActiveSchedules].
  List<MedScheduleEntity> listAllSchedules() => medScheduleBox.getAll();

  void deleteMedSchedule(String uid) {
    final schedule = getMedScheduleByUid(uid);
    if (schedule != null) medScheduleBox.remove(schedule.obxId);
  }

  // ─── MedLog ──────────────────────────────────────────────────────────────

  int putMedLog(MedLogEntity log) => medLogBox.put(log);

  /// Logs for a specific schedule, optionally filtered to today.
  List<MedLogEntity> logsForSchedule(String scheduleUid, {bool todayOnly = false}) {
    final schedule = getMedScheduleByUid(scheduleUid);
    if (schedule == null) return [];
    final logs = schedule.logs.toList();
    if (!todayOnly) return logs;

    final todayPrefix = DateTime.now().toIso8601String().substring(0, 10);
    return logs.where((l) => l.takenAt.startsWith(todayPrefix)).toList();
  }

  /// Med doses logged across all schedules. Lexicographic compare on
  /// ISO-8601 strings is monotonic so it doubles as chronological order.
  List<MedLogEntity> listMedLogs({DateTime? since}) {
    if (since == null) return medLogBox.getAll();
    return medLogBox
        .query(MedLogEntity_.takenAt.greaterOrEqual(since.toIso8601String()))
        .build()
        .find();
  }

  /// Reminders the patient (or caregiver) has marked done. [since] filters
  /// on `updatedAt` since that's when `markReminderDone` stamps the row.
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

  // ─── Relationship ────────────────────────────────────────────────────────

  int putRelationship(RelationshipEntity rel) => relationshipBox.put(rel);

  List<RelationshipEntity> relationshipsForPerson(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final obxId = person.obxId;
    return relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(obxId) |
               RelationshipEntity_.toPerson.equals(obxId))
        .build()
        .find();
  }

  // ─── Place ───────────────────────────────────────────────────────────────

  int putPlace(PlaceEntity place) => placeBox.put(place);

  PlaceEntity? getPlaceByUid(String uid) =>
      placeBox.query(PlaceEntity_.uid.equals(uid)).build().findFirst();

  List<PlaceEntity> listPlaces() => placeBox.getAll();

  PlaceEntity? findPlaceByWifiSsid(String ssid) {
    if (ssid.isEmpty) return null;
    return placeBox.query(PlaceEntity_.wifiSsid.equals(ssid)).build().findFirst();
  }

  void deletePlace(String uid) {
    final place = getPlaceByUid(uid);
    if (place != null) placeBox.remove(place.obxId);
  }

  // ─── Utility ─────────────────────────────────────────────────────────────

  void close() => store.close();
}
