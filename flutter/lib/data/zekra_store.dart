import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import '../services/notification_service.dart';
import '../vision/relations.dart';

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

  /// Wipe every ObjectBox row across all 13 entities. Used by the caregiver
  /// "Reset all data" action — clears profile + PIN + family + memories +
  /// reminders + meds + notes + places, taking the app back to onboarding.
  /// The downloaded Gemma model file in `app_flutter/model.litertlm` and
  /// the ArcFace ONNX in `app_flutter/w600k_r50.onnx` are untouched (they
  /// live outside ObjectBox), so no re-download is needed.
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

  /// Name search. Default excludes the SELF row — the patient themselves
  /// shouldn't surface in agent fuzzy-match or face-search hits. Caregiver
  /// flows that build kinship edges (Add relative) pass [includeSelf]=true
  /// so "Sarah's parent is Eleanor" can pick the patient as the parent.
  List<PersonEntity> findPeopleByName(String name, {bool includeSelf = false}) {
    final condition = includeSelf
        ? PersonEntity_.name.contains(name, caseSensitive: false)
        : PersonEntity_.name.contains(name, caseSensitive: false) &
            PersonEntity_.isSelf.equals(false);
    return personBox.query(condition).build().find();
  }

  /// The singleton SELF Person (the patient). Created at onboarding by
  /// [PatientProfileRepository.saveWithSelfPerson] and kept in sync with
  /// [PatientProfileEntity] on caregiver-mode profile edits.
  PersonEntity? selfPerson() =>
      personBox.query(PersonEntity_.isSelf.equals(true)).build().findFirst();

  /// Transactional cascade delete: scrubs every [RelationshipEntity] incident
  /// to the row, then removes the Person. Refuses to delete the SELF row —
  /// the patient is not deletable from the People graph.
  void deletePerson(String uid) {
    store.runInTransaction(TxMode.write, () {
      final person = getPersonByUid(uid);
      if (person == null) return;
      if (person.isSelf) {
        throw StateError('Cannot delete the SELF person');
      }
      final obxId = person.obxId;
      final incidentEdges = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(obxId) |
              RelationshipEntity_.toPerson.equals(obxId))
          .build()
          .find();
      for (final edge in incidentEdges) {
        relationshipBox.remove(edge.obxId);
      }
      personBox.remove(obxId);
    });
  }

  // ─── Photo ───────────────────────────────────────────────────────────────

  int putPhoto(PhotoEntity photo) => photoBox.put(photo);

  PhotoEntity? getPhotoByUid(String uid) =>
      photoBox.query(PhotoEntity_.uid.equals(uid)).build().findFirst();

  List<PhotoEntity> listPhotos() => photoBox.getAll();

  void deletePhoto(String uid) {
    final photo = getPhotoByUid(uid);
    if (photo == null) return;
    // Cascade: drop face detections that lived on this photo BEFORE removing
    // the photo row. Otherwise the FaceDetectionEntity rows stay in the box
    // with `photo.target=null` but still pointing at their person — HNSW
    // search continues matching that ghost embedding to the now-photo-less
    // person, so "Possible matches" surfaces an entry with no thumbnail to
    // render. Same cascade gap deletePerson has — fix locally for now;
    // global cleanup is a separate pass.
    for (final face in photo.faces.toList()) {
      faceBox.remove(face.obxId);
    }
    photoBox.remove(photo.obxId);
  }

  // ─── FaceDetection ───────────────────────────────────────────────────────

  int putFaceDetection(FaceDetectionEntity face) => faceBox.put(face);

  FaceDetectionEntity? getFaceByUid(String uid) =>
      faceBox.query(FaceDetectionEntity_.uid.equals(uid)).build().findFirst();

  /// HNSW nearest-neighbor search on face embeddings.
  /// Returns faces with scores, filtered to only labeled faces (have a person link).
  ///
  /// When `labeledOnly` is true we oversample (`topK * 10`) before filtering.
  /// Otherwise the just-inserted unlabeled faces from the current ingest
  /// batch always win the topK slots — they're literally closer to the query
  /// than any labeled face — and the post-filter wipes everything, leaving
  /// the cluster with no "Possible match" suggestion. Re-ingesting a photo
  /// that's already in the library hit this every time.
  List<ObjectWithScore<FaceDetectionEntity>> searchFaces(
    List<double> queryEmbedding, {
    int topK = 3,
    bool labeledOnly = true,
  }) {
    final searchK = labeledOnly ? topK * 10 : topK;
    final query = faceBox
        .query(FaceDetectionEntity_.embedding.nearestNeighborsF32(queryEmbedding, searchK))
        .build();
    final results = query.findWithScores();
    query.close();

    if (!labeledOnly) return results;

    // Filter to faces that have an OF_PERSON link (person.targetId != 0),
    // then trim back to the requested topK.
    return results
        .where((r) => r.object.person.targetId != 0)
        .take(topK)
        .toList();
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

  /// Memories whose `photo` relation points at the photo with [photoUid].
  /// In practice this is 0 or 1 (the data model treats Memory→Photo as 1:1),
  /// but we return a list so callers can decide whether to dedupe.
  List<MemoryEntity> memoriesForPhoto(String photoUid) {
    final photo = getPhotoByUid(photoUid);
    if (photo == null) return const [];
    return memoryBox
        .query(MemoryEntity_.photo.equals(photo.obxId))
        .build()
        .find();
  }

  /// Case-insensitive substring search over memory titles. Returns
  /// memories whose title contains [query]. Used by `tell_me_about` for
  /// keyword resolution when the input doesn't match a person name or
  /// relation alias (e.g. "Christmas", "wedding", "Beirut").
  List<MemoryEntity> searchMemoriesByTitle(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return memoryBox
        .query(MemoryEntity_.title.contains(trimmed, caseSensitive: false))
        .build()
        .find();
  }

  /// Case-insensitive substring search over memory descriptions. Used as
  /// the fallback after `searchMemoriesByTitle` returns empty — title-first
  /// keeps precision high (description matches are noisier).
  List<MemoryEntity> searchMemoriesByDescription(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return memoryBox
        .query(MemoryEntity_.description.contains(trimmed, caseSensitive: false))
        .build()
        .find();
  }

  void deleteMemory(String uid) {
    final memory = getMemoryByUid(uid);
    if (memory != null) memoryBox.remove(memory.obxId);
  }

  // ─── Event ───────────────────────────────────────────────────────────────

  int putEvent(EventEntity event) => eventBox.put(event);

  // Upsert by uid — used for Google Calendar sync to avoid duplicate inserts.
  int upsertEvent(EventEntity incoming) {
    final existing = getEventByUid(incoming.uid);
    if (existing != null) {
      existing.title = incoming.title;
      existing.description = incoming.description;
      existing.eventDate = incoming.eventDate;
      existing.eventType = incoming.eventType;
      existing.updatedAt = incoming.updatedAt;
      return eventBox.put(existing);
    }
    return eventBox.put(incoming);
  }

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

  /// Flip a reminder to done. When [scheduler] is provided, also cancels the
  /// matching local notification — that's the path callers almost always
  /// want, since a closed reminder firing at its trigger time is a
  /// confidence-erosion bug for AD patients ("I just told it I did this").
  /// The bare path (no scheduler) is kept for tests and the prune sweep.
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

  List<ReminderEntity> remindersForMedSchedule(String scheduleUid) {
    final schedule = getMedScheduleByUid(scheduleUid);
    if (schedule == null) return [];
    return schedule.reminders.toList();
  }

  // ─── Note ────────────────────────────────────────────────────────────────

  int putNote(NoteEntity note) => noteBox.put(note);

  List<NoteEntity> notesByTopic(String topic) =>
      noteBox.query(NoteEntity_.topic.equals(topic)).build().find();

  /// Fuzzy match: any note whose topic contains or is contained by [query].
  /// Used by `lookup` when an exact-topic search returns nothing — surfaces
  /// neighboring saved facts ("keys" → finds `car_keys`, `house_keys`).
  /// Excludes exact matches since callers fall through from `notesByTopic`.
  ///
  /// Topics shorter than 3 chars are skipped — `q.contains(t)` is true for
  /// every query when `t` is empty or a single common letter, which would
  /// pull stub/orphan notes into every lookup.
  List<NoteEntity> notesByTopicSubstring(String query) {
    final q = query.toLowerCase();
    if (q.length < 3) return const [];
    return noteBox
        .getAll()
        .where((note) {
          final t = note.topic.toLowerCase();
          if (t.length < 3 || t == q) return false;
          return t.contains(q) || q.contains(t);
        })
        .toList();
  }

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

  /// Insert a dose log, deduping double-taps. If a log for [schedule] was
  /// inserted within [_medLogDedupeWindow], the new write is dropped and the
  /// existing row's id returned. Reason: AD patients often re-tap the
  /// "Taken" button before the UI repaints, and the cost of a duplicate log
  /// is silent overdose-risk in the adherence display.
  ///
  /// Skipped doses (caregiver-resolved as missed) bypass the dedupe window —
  /// recording a skip right after a taken log is intentional and must
  /// always go through.
  ///
  /// [schedule] is required so we never have to read the id back off
  /// `log.medSchedule.target` / `targetId`. The ToOne getter throws on a
  /// fresh, unattached entity, and that crash used to silently kill the
  /// Taken-button tap; passing the schedule explicitly removes the entire
  /// class of footgun.
  /// Insert a dose log. When [scheduler] is provided, cancels notifications
  /// for any same-day reminders that get auto-closed by the dose write —
  /// callers should pass it in so a logged 8am dose doesn't fire its 8am
  /// reminder a beat later.
  Future<int> putMedLog(
    MedLogEntity log, {
    required MedScheduleEntity schedule,
    NotificationScheduler? scheduler,
  }) async {
    log.medSchedule.target = schedule;
    if (!log.skipped) {
      final cutoff = DateTime.now().subtract(_medLogDedupeWindow);
      final recent = medLogBox
          .query(
            MedLogEntity_.medSchedule.equals(schedule.obxId) &
                MedLogEntity_.takenAt.greaterOrEqual(cutoff.toIso8601String()),
          )
          .build()
          .find();
      if (recent.any((l) => !l.skipped)) {
        return recent.firstWhere((l) => !l.skipped).obxId;
      }
    }
    final obxId = medLogBox.put(log);
    // Close out the per-dose reminder for the same calendar day so it
    // stops appearing in `today_summary`'s "Due today" list. Skipped
    // logs also close the reminder — the patient shouldn't be re-nudged
    // for a dose the caregiver explicitly recorded as missed.
    final takenAt = DateTime.tryParse(log.takenAt);
    if (takenAt != null) {
      await _closeMedRemindersFor(schedule, takenAt, scheduler: scheduler);
    }
    return obxId;
  }

  Future<void> _closeMedRemindersFor(
    MedScheduleEntity schedule,
    DateTime when, {
    NotificationScheduler? scheduler,
  }) async {
    final dayStart = DateTime(when.year, when.month, when.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    for (final reminder in schedule.reminders) {
      if (reminder.done) continue;
      final triggerAt = reminder.triggerAt;
      if (triggerAt == null) continue;
      final dt = DateTime.tryParse(triggerAt);
      if (dt == null) continue;
      if (!dt.isBefore(dayStart) && dt.isBefore(dayEnd)) {
        await markReminderDone(reminder.uid, scheduler: scheduler);
      }
    }
  }

  static const Duration _medLogDedupeWindow = Duration(seconds: 60);

  /// Logs for a specific schedule, optionally filtered to today.
  List<MedLogEntity> logsForSchedule(String scheduleUid, {bool todayOnly = false}) {
    final schedule = getMedScheduleByUid(scheduleUid);
    if (schedule == null) return [];
    final logs = schedule.logs.toList();
    if (!todayOnly) return logs;

    final todayPrefix = DateTime.now().toIso8601String().substring(0, 10);
    return logs.where((l) => l.takenAt.startsWith(todayPrefix)).toList();
  }

  /// Today's dose times for [schedule] that are 6h+ past with no log
  /// claiming them. Surfaces on the caregiver's "Unverified doses" panel —
  /// the patient view stops showing these so AD patients aren't asked to
  /// recall whether they took a pill hours ago. The same `[dose-30min,
  /// dose+4h]` window used by the patient card defines "claimed" here.
  List<DateTime> unverifiedDosesToday(MedScheduleEntity schedule) =>
      _pendingDosesToday(schedule, minPastDue: const Duration(hours: 6));

  /// Today's scheduled doses the patient has *not* already logged, regardless
  /// of time-of-day. Used by `log_dose_taken` so any verbal "I took my pills"
  /// records the dose — including the early case ("just took my 9am at 8:45")
  /// and the confused-patient case (a 1am claim about today's 9am dose). The
  /// log carries `confirmedBy: 'patient_verbal'` so the caregiver UI can
  /// surface it for verification rather than treating it as authoritative.
  ///
  /// Distinct from [unverifiedDosesToday], which uses a 6h-overdue gate for
  /// the caregiver's "missed doses" banner — that gate is right for
  /// surfacing missed adherence but wrong for accepting a verbal claim,
  /// because it silently rejected every on-time and early confirmation.
  List<DateTime> claimableDosesToday(MedScheduleEntity schedule) =>
      _pendingDosesToday(schedule, minPastDue: null);

  /// Shared body for [unverifiedDosesToday] + [claimableDosesToday]. When
  /// `minPastDue` is non-null, a dose is included only when
  /// `now >= dose + minPastDue` (e.g. `+6h` for "missed doses"). When it's
  /// null, every today-scheduled dose qualifies — the claimable surface
  /// accepts confirmations regardless of time-of-day. In both cases an
  /// existing MedLog within `[dose - 30min, dose + 4h]` suppresses it.
  List<DateTime> _pendingDosesToday(
    MedScheduleEntity schedule, {
    required Duration? minPastDue,
  }) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final logs = logsForSchedule(schedule.uid, todayOnly: true);
    final logTimes = logs
        .map((l) => DateTime.tryParse(l.takenAt))
        .whereType<DateTime>()
        .toList();

    final pending = <DateTime>[];
    for (final timeStr in schedule.times) {
      final parts = timeStr.split(':');
      if (parts.length != 2) continue;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null) continue;
      final dose = today.add(Duration(hours: hour, minutes: minute));
      if (minPastDue != null && now.isBefore(dose.add(minPastDue))) continue;
      final earliest = dose.subtract(const Duration(minutes: 30));
      final latest = dose.add(const Duration(hours: 4));
      final claimed = logTimes.any(
          (t) => !t.isBefore(earliest) && !t.isAfter(latest));
      if (!claimed) pending.add(dose);
    }
    return pending;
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
  //
  // Atomic-edge model. See docs/decisions.md 2026-04-27.
  //   - parent / non-kin: stored as one row. Inverse direction (child for
  //     parent; nothing for non-kin) is derived at query time.
  //   - spouse / sibling: symmetric; two rows written so any from/to query
  //     picks them up without special-casing direction.

  /// Write an atomic relationship edge. Validates [type] against
  /// [RelationType.all], dedups against an existing identical edge, and writes
  /// the inverse row in the same transaction for symmetric types.
  ///
  /// Returns the obxId of the primary row (the inverse, if any, is stored but
  /// not surfaced — `relationshipsForPerson` finds both directions).
  /// Remove every [RelationshipEntity] row whose endpoints are exactly
  /// `{uidA, uidB}` (either direction). Used by the "Edit relationship"
  /// affordance on the People sheet so re-selecting a role replaces rather
  /// than stacks edges. Runs in one transaction.
  int clearRelationshipsBetween(String uidA, String uidB) {
    return store.runInTransaction(TxMode.write, () {
      final hits = relationshipBox.getAll().where((edge) {
        final fromUid = edge.fromPerson.target?.uid;
        final toUid = edge.toPerson.target?.uid;
        return (fromUid == uidA && toUid == uidB) ||
            (fromUid == uidB && toUid == uidA);
      }).toList();
      for (final edge in hits) {
        relationshipBox.remove(edge.obxId);
      }
      return hits.length;
    });
  }

  /// Delete every edge of [type] incident to [uid] (either direction). Used
  /// to enforce singleton roles like `caregiver` and `spouse` — picking a
  /// new caregiver should not silently leave the prior one wired up.
  int removeAllRelationshipsOfTypeFor(String uid, String type) {
    return store.runInTransaction(TxMode.write, () {
      final hits = relationshipBox.getAll().where((edge) {
        if (edge.relationType != type) return false;
        final fromUid = edge.fromPerson.target?.uid;
        final toUid = edge.toPerson.target?.uid;
        return fromUid == uid || toUid == uid;
      }).toList();
      for (final edge in hits) {
        relationshipBox.remove(edge.obxId);
      }
      return hits.length;
    });
  }

  /// Delete every row of [type] (in either direction) between [uidA] and
  /// [uidB]. Used by multi-select role chips so unticking "Spouse" removes
  /// just the spouse edges while leaving e.g. a coexisting "Caregiver" edge
  /// intact.
  int removeRelationshipOfType(String uidA, String uidB, String type) {
    return store.runInTransaction(TxMode.write, () {
      final hits = relationshipBox.getAll().where((edge) {
        if (edge.relationType != type) return false;
        final fromUid = edge.fromPerson.target?.uid;
        final toUid = edge.toPerson.target?.uid;
        return (fromUid == uidA && toUid == uidB) ||
            (fromUid == uidB && toUid == uidA);
      }).toList();
      for (final edge in hits) {
        relationshipBox.remove(edge.obxId);
      }
      return hits.length;
    });
  }

  int writeRelationship(String fromUid, String toUid, String type) {
    if (!RelationType.all.contains(type)) {
      throw ArgumentError.value(type, 'type', 'unknown RelationType');
    }
    if (fromUid == toUid) {
      throw ArgumentError('relationship endpoints must differ');
    }
    return store.runInTransaction(TxMode.write, () {
      final fromPerson = getPersonOrThrow(fromUid);
      final toPerson = getPersonOrThrow(toUid);

      final existing = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(fromPerson.obxId) &
              RelationshipEntity_.toPerson.equals(toPerson.obxId) &
              RelationshipEntity_.relationType.equals(type))
          .build()
          .findFirst();
      if (existing != null) return existing.obxId;

      final primary = RelationshipEntity(relationType: type)
        ..fromPerson.target = fromPerson
        ..toPerson.target = toPerson;
      final primaryId = relationshipBox.put(primary);

      if (RelationType.symmetric.contains(type)) {
        final inverse = relationshipBox
            .query(RelationshipEntity_.fromPerson.equals(toPerson.obxId) &
                RelationshipEntity_.toPerson.equals(fromPerson.obxId) &
                RelationshipEntity_.relationType.equals(type))
            .build()
            .findFirst();
        if (inverse == null) {
          relationshipBox.put(
            RelationshipEntity(relationType: type)
              ..fromPerson.target = toPerson
              ..toPerson.target = fromPerson,
          );
        }
      }

      // Sibling is an equivalence relation: my sibling's siblings are also my
      // siblings. Eagerly close the group on write so reads stay simple and
      // describeRelationToSelf doesn't fall through to 'family'. The closure
      // also unions the parent set across the group (MVP no half/step), so
      // adding a child via a sibling's card auto-creates the parent edge.
      if (type == RelationType.sibling) {
        _closeSiblingGroup(fromPerson, toPerson);
      }

      // Symmetric trigger: when adding a parent edge to a child who already
      // has siblings, propagate the parent to those siblings too. Mirrors
      // the sibling-write path above so both orderings (siblings-first +
      // parent-later, or parent-first + siblings-later) end up with the
      // same closed-parent invariant.
      if (type == RelationType.parent) {
        _propagateParentToSiblings(fromPerson, toPerson);
      }

      // MVP happy-path invariant: at most one spouse per person. Fires in
      // debug only — release builds tolerate the inconsistency rather than
      // crash the caregiver mid-edit. See plan §"Second spouses".
      assert(() {
        if (type != RelationType.spouse) return true;
        for (final personObxId in [fromPerson.obxId, toPerson.obxId]) {
          final spouseRows = relationshipBox
              .query(RelationshipEntity_.fromPerson.equals(personObxId) &
                  RelationshipEntity_.relationType.equals(RelationType.spouse))
              .build()
              .find();
          if (spouseRows.length > 1) {
            throw StateError(
              'Person $personObxId now has ${spouseRows.length} spouse rows — '
              'multi-spouse is out of scope for MVP',
            );
          }
        }
        return true;
      }());

      return primaryId;
    });
  }

  /// Idempotent migration: walk every stored sibling row and union its
  /// endpoints' groups so legacy data written before eager closure was added
  /// becomes consistent. Safe to call on every app start.
  void backfillSiblingClosure() {
    store.runInTransaction(TxMode.write, () {
      final rows = relationshipBox
          .query(RelationshipEntity_.relationType.equals(RelationType.sibling))
          .build()
          .find();
      for (final edge in rows) {
        final from = edge.fromPerson.target;
        final to = edge.toPerson.target;
        if (from == null || to == null) continue;
        _closeSiblingGroup(from, to);
      }
    });
  }

  /// Union the existing sibling groups of [a] and [b] with {a, b} and write
  /// every missing pairwise `sibling` row (both directions). Caller is
  /// responsible for being inside a write transaction.
  void _closeSiblingGroup(PersonEntity a, PersonEntity b) {
    final group = <int, PersonEntity>{a.obxId: a, b.obxId: b};
    for (final seed in [a, b]) {
      final peers = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(seed.obxId) &
              RelationshipEntity_.relationType.equals(RelationType.sibling))
          .build()
          .find();
      for (final edge in peers) {
        final peer = edge.toPerson.target;
        if (peer != null) group[peer.obxId] = peer;
      }
    }
    final members = group.values.toList();
    for (final x in members) {
      for (final y in members) {
        if (x.obxId == y.obxId) continue;
        final exists = relationshipBox
            .query(RelationshipEntity_.fromPerson.equals(x.obxId) &
                RelationshipEntity_.toPerson.equals(y.obxId) &
                RelationshipEntity_.relationType.equals(RelationType.sibling))
            .build()
            .findFirst();
        if (exists != null) continue;
        relationshipBox.put(
          RelationshipEntity(relationType: RelationType.sibling)
            ..fromPerson.target = x
            ..toPerson.target = y,
        );
      }
    }

    // Union the parent sets across the sibling group. MVP happy-path treats
    // every sibling as a full sibling (no half/step distinctions), so a
    // member's parents are everyone's parents. Without this, adding a
    // sibling through a child's card (the common path — "this is Sarah's
    // brother, my other son") leaves the new sibling unparented, and
    // `describeRelationToSelf` falls through to 'family' instead of 'child'
    // because no `parent(SELF, new_kid)` edge exists.
    final allParents = <int, PersonEntity>{};
    for (final m in members) {
      final parentRows = relationshipBox
          .query(RelationshipEntity_.toPerson.equals(m.obxId) &
              RelationshipEntity_.relationType.equals(RelationType.parent))
          .build()
          .find();
      for (final edge in parentRows) {
        final parent = edge.fromPerson.target;
        if (parent != null) allParents[parent.obxId] = parent;
      }
    }
    for (final parent in allParents.values) {
      for (final m in members) {
        if (parent.obxId == m.obxId) continue;
        final exists = relationshipBox
            .query(RelationshipEntity_.fromPerson.equals(parent.obxId) &
                RelationshipEntity_.toPerson.equals(m.obxId) &
                RelationshipEntity_.relationType.equals(RelationType.parent))
            .build()
            .findFirst();
        if (exists != null) continue;
        relationshipBox.put(
          RelationshipEntity(relationType: RelationType.parent)
            ..fromPerson.target = parent
            ..toPerson.target = m,
        );
      }
    }
  }

  /// Write `parent(parent, sibling)` for every sibling of [child] that
  /// doesn't already have an edge from [parent]. Called from
  /// [writeRelationship] after a fresh `parent` row lands so the
  /// shared-parents invariant for siblings stays closed even when parent
  /// edges arrive later than the sibling edges. Caller owns the write
  /// transaction.
  void _propagateParentToSiblings(
      PersonEntity parent, PersonEntity child) {
    final siblingRows = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(child.obxId) &
            RelationshipEntity_.relationType.equals(RelationType.sibling))
        .build()
        .find();
    for (final edge in siblingRows) {
      final sibling = edge.toPerson.target;
      if (sibling == null || sibling.obxId == parent.obxId) continue;
      final exists = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(parent.obxId) &
              RelationshipEntity_.toPerson.equals(sibling.obxId) &
              RelationshipEntity_.relationType.equals(RelationType.parent))
          .build()
          .findFirst();
      if (exists != null) continue;
      relationshipBox.put(
        RelationshipEntity(relationType: RelationType.parent)
          ..fromPerson.target = parent
          ..toPerson.target = sibling,
      );
    }
  }

  /// Delete a relationship edge by obxId. For symmetric types, the inverse
  /// row is removed in the same transaction; otherwise just the one row.
  void deleteRelationship(int relationshipObxId) {
    store.runInTransaction(TxMode.write, () {
      final edge = relationshipBox.get(relationshipObxId);
      if (edge == null) return;
      relationshipBox.remove(relationshipObxId);
      if (!RelationType.symmetric.contains(edge.relationType)) return;
      final fromObxId = edge.fromPerson.targetId;
      final toObxId = edge.toPerson.targetId;
      final inverse = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(toObxId) &
              RelationshipEntity_.toPerson.equals(fromObxId) &
              RelationshipEntity_.relationType.equals(edge.relationType))
          .build()
          .findFirst();
      if (inverse != null) relationshipBox.remove(inverse.obxId);
    });
  }

  /// All edges incident to [personUid] (either direction). Used by the People
  /// graph snapshot loader and `PersonSheet`.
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

  /// Every relationship row in the store — used by the graph snapshot loader.
  List<RelationshipEntity> listRelationships() => relationshipBox.getAll();

  /// Build a frozen [RelationGraphSnapshot] for traversal. One read of the
  /// Person + Relationship boxes; the snapshot is a normal Dart object that
  /// can be passed to pure-Dart [describeRelationToSelf] without further
  /// ObjectBox calls.
  RelationGraphSnapshot relationGraphSnapshot() {
    return RelationGraphSnapshot.from(
      people: listPeople(),
      relationships: listRelationships(),
    );
  }

  /// People with a `parent(X, person)` edge.
  List<PersonEntity> parentsOf(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final edges = relationshipBox
        .query(RelationshipEntity_.toPerson.equals(person.obxId) &
            RelationshipEntity_.relationType.equals(RelationType.parent))
        .build()
        .find();
    return edges.map((e) => e.fromPerson.target).whereType<PersonEntity>().toList();
  }

  /// People with a `parent(person, X)` edge — the child direction is derived,
  /// never stored.
  List<PersonEntity> childrenOf(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final edges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(person.obxId) &
            RelationshipEntity_.relationType.equals(RelationType.parent))
        .build()
        .find();
    return edges.map((e) => e.toPerson.target).whereType<PersonEntity>().toList();
  }

  List<PersonEntity> spousesOf(String personUid) =>
      _symmetricPeers(personUid, RelationType.spouse);

  List<PersonEntity> siblingsOf(String personUid) =>
      _symmetricPeers(personUid, RelationType.sibling);

  /// People with the given [role] relative to SELF. Used by `tell_me_about`
  /// for relation-based queries ("my doctor", "my daughter"). Returns
  /// empty list if SELF doesn't exist or the role yields no matches.
  ///
  /// [role] is one of [RelationRole]'s constants — `parent`, `child`,
  /// `spouse`, `sibling`, `doctor`, `friend`, `neighbor`, `caregiver`.
  /// The role must already be canonical; callers needing alias-resolution
  /// pass through `RelationRole.fromAlias` first.
  List<PersonEntity> findPeopleByRelationToSelf(String role) {
    final self = selfPerson();
    if (self == null) return const [];
    return switch (role) {
      RelationRole.parent => parentsOf(self.uid),
      RelationRole.child => childrenOf(self.uid),
      RelationRole.spouse => spousesOf(self.uid),
      RelationRole.sibling => siblingsOf(self.uid),
      // Non-kin: doctor / friend / neighbor / caregiver are stored as raw
      // string `relationType` rows from SELF outward.
      _ => _nonKinPeersOf(self, role),
    };
  }

  List<PersonEntity> _nonKinPeersOf(PersonEntity self, String role) {
    final edges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(self.obxId) &
            RelationshipEntity_.relationType.equals(role))
        .build()
        .find();
    return edges.map((e) => e.toPerson.target).whereType<PersonEntity>().toList();
  }

  /// Non-kin tags this person carries. v1 stores them as outgoing edges from
  /// SELF, so for SELF this returns the doctor / friend / neighbor / caregiver
  /// rows; for others it returns whichever direction was written.
  List<PersonEntity> nonKinOf(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final edges = relationshipBox
        .query((RelationshipEntity_.fromPerson.equals(person.obxId) |
                RelationshipEntity_.toPerson.equals(person.obxId)) &
            RelationshipEntity_.relationType.oneOf(RelationType.nonKin.toList()))
        .build()
        .find();
    return edges
        .map((e) => e.fromPerson.targetId == person.obxId
            ? e.toPerson.target
            : e.fromPerson.target)
        .whereType<PersonEntity>()
        .toList();
  }

  List<PersonEntity> _symmetricPeers(String personUid, String type) {
    assert(RelationType.symmetric.contains(type));
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    // Symmetric edges are stored both directions; reading via fromPerson is
    // sufficient and avoids returning the same peer twice.
    final edges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(person.obxId) &
            RelationshipEntity_.relationType.equals(type))
        .build()
        .find();
    return edges.map((e) => e.toPerson.target).whereType<PersonEntity>().toList();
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

  /// Closest saved place whose `radiusMeters` covers the given coordinates,
  /// or null if no place matches. Used to auto-tag a photo's location from
  /// its EXIF GPS — same maths the chat-time `Location:` block uses.
  PlaceEntity? findPlaceForCoordinates(double latitude, double longitude) {
    PlaceEntity? best;
    double bestDistance = double.infinity;
    for (final place in placeBox.getAll()) {
      final distance =
          _haversineMeters(latitude, longitude, place.latitude, place.longitude);
      if (distance <= place.radiusMeters && distance < bestDistance) {
        best = place;
        bestDistance = distance;
      }
    }
    return best;
  }

  void deletePlace(String uid) {
    final place = getPlaceByUid(uid);
    if (place != null) placeBox.remove(place.obxId);
  }

  // ─── Utility ─────────────────────────────────────────────────────────────

  void close() => store.close();
}

/// Great-circle distance in metres between two WGS-84 coordinates.
double _haversineMeters(double lat1, double lon1, double lat2, double lon2) {
  const earthRadiusMeters = 6371000.0;
  double toRadians(double degrees) => degrees * math.pi / 180.0;
  final dLat = toRadians(lat2 - lat1);
  final dLon = toRadians(lon2 - lon1);
  final sinDLat = math.sin(dLat / 2);
  final sinDLon = math.sin(dLon / 2);
  final a = sinDLat * sinDLat +
      math.cos(toRadians(lat1)) * math.cos(toRadians(lat2)) * sinDLon * sinDLon;
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusMeters * c;
}
