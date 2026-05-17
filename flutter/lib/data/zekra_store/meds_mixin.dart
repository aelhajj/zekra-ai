// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin MedsMixin on _ZekraStoreBoxes, RemindersMixin {
  static const Duration _medLogDedupeWindow = Duration(seconds: 60);

  int putMedSchedule(MedScheduleEntity schedule) => medScheduleBox.put(schedule);

  MedScheduleEntity? getMedScheduleByUid(String uid) =>
      medScheduleBox.query(MedScheduleEntity_.uid.equals(uid)).build().findFirst();

  List<MedScheduleEntity> listActiveSchedules() =>
      medScheduleBox.query(MedScheduleEntity_.active.equals(true)).build().find();

  /// Collapses identical (medication, dosage, times) active schedules so a
  /// caregiver-side dupe doesn't pump 8x the same OS notification or 8x the
  /// same line in the patient render. Patient UI + agent tools + the
  /// reminder materializer all key off this list, so they stay aligned on
  /// which dupe wins. Keys off `times`, not `timesJson`, to avoid a
  /// stale-serialization drift. Returns the deduped survivors followed by
  /// the dropped duplicates so callers that need to clean up after a dupe
  /// (e.g. cancelling its already-scheduled OS notifications) can do so
  /// without re-running the dedup logic.
  ({List<MedScheduleEntity> kept, List<MedScheduleEntity> dropped})
      partitionActiveSchedulesByDedup() {
    final seen = <String, MedScheduleEntity>{};
    final dropped = <MedScheduleEntity>[];
    for (final s in listActiveSchedules()) {
      final timesKey = (List<String>.from(s.times)..sort()).join(',');
      final key =
          '${s.medication.toLowerCase()}|${s.dosage.toLowerCase()}|$timesKey';
      final existing = seen[key];
      if (existing == null) {
        seen[key] = s;
      } else {
        dropped.add(s);
      }
    }
    return (kept: seen.values.toList(), dropped: dropped);
  }

  List<MedScheduleEntity> dedupedActiveSchedules() =>
      partitionActiveSchedulesByDedup().kept;

  /// Active + inactive. Caregiver UI needs both to reactivate paused
  /// regimens; patient `today_tab` + materializer only need active.
  List<MedScheduleEntity> listAllSchedules() => medScheduleBox.getAll();

  void deleteMedSchedule(String uid) {
    final schedule = getMedScheduleByUid(uid);
    if (schedule != null) medScheduleBox.remove(schedule.obxId);
  }

  List<ReminderEntity> remindersForMedSchedule(String scheduleUid) {
    final schedule = getMedScheduleByUid(scheduleUid);
    if (schedule == null) return [];
    return schedule.reminders.toList();
  }

  /// Dedupes double-taps within [_medLogDedupeWindow] — AD patients often
  /// re-tap "Taken" and a duplicate log is silent overdose-risk in the
  /// adherence display. Skipped doses bypass dedupe (a skip right after a
  /// taken log is intentional). [schedule] is required: the ToOne getter
  /// throws on a fresh entity and used to silently kill the Taken tap.
  /// Pass [scheduler] to cancel same-day reminders auto-closed by this dose.
  Future<int> putMedLog(
    MedLogEntity log, {
    required MedScheduleEntity schedule,
    NotificationScheduler? scheduler,
  }) async {
    log.medSchedule.target = schedule;
    // Synchronous read+put inside a single write txn — the reminder-cancel
    // await (notification plugin platform channel) has to happen outside.
    final (obxId, remindersToClose) = store.runInTransaction(TxMode.write, () {
      if (!log.skipped) {
        final cutoff = DateTime.now().subtract(_medLogDedupeWindow);
        final recent = medLogBox
            .query(
              MedLogEntity_.medSchedule.equals(schedule.obxId) &
                  MedLogEntity_.takenAt.greaterOrEqual(cutoff.toIso8601String()),
            )
            .build()
            .find();
        final duplicate = recent.firstWhereOrNull((l) => !l.skipped);
        if (duplicate != null) {
          return (duplicate.obxId, const <ReminderEntity>[]);
        }
      }
      final newId = medLogBox.put(log);
      final takenAt = DateTime.tryParse(log.takenAt);
      final toClose = <ReminderEntity>[];
      if (takenAt != null) {
        final dayStart = DateTime(takenAt.year, takenAt.month, takenAt.day);
        final dayEnd = dayStart.add(const Duration(days: 1));
        for (final reminder in schedule.reminders) {
          if (reminder.done) continue;
          final triggerAt = reminder.triggerAt;
          if (triggerAt == null) continue;
          final dt = DateTime.tryParse(triggerAt);
          if (dt == null) continue;
          if (!dt.isBefore(dayStart) && dt.isBefore(dayEnd)) {
            toClose.add(reminder);
          }
        }
      }
      return (newId, toClose);
    });
    // Close same-day reminder for skipped logs too — patient shouldn't be
    // re-nudged for a dose the caregiver explicitly recorded as missed.
    for (final reminder in remindersToClose) {
      await markReminderDone(reminder.uid, scheduler: scheduler);
    }
    return obxId;
  }

List<MedLogEntity> logsForSchedule(String scheduleUid, {bool todayOnly = false}) {
    final schedule = getMedScheduleByUid(scheduleUid);
    if (schedule == null) return [];
    final logs = schedule.logs.toList();
    if (!todayOnly) return logs;

    final todayPrefix = DateTime.now().toIso8601String().substring(0, 10);
    return logs.where((l) => l.takenAt.startsWith(todayPrefix)).toList();
  }

  /// Today's doses 6h+ past with no log. Patient view hides these so AD
  /// patients aren't asked to recall pills from hours ago; caregiver
  /// "Unverified doses" surfaces them. Claim window: [dose-30min, dose+4h].
  List<DateTime> unverifiedDosesToday(MedScheduleEntity schedule) =>
      _pendingDosesToday(schedule, minPastDue: const Duration(hours: 6));

  /// Today's unlogged doses regardless of time-of-day — accepts verbal
  /// "I took my pills" including early ("8:45 for the 9am") and confused-
  /// patient (1am claim about today's 9am) cases. Distinct from
  /// [unverifiedDosesToday]'s 6h gate, which rejected early confirmations.
  List<DateTime> claimableDosesToday(MedScheduleEntity schedule) =>
      _pendingDosesToday(schedule, minPastDue: null);

  /// `minPastDue` non-null: dose included only when `now >= dose + minPastDue`.
  /// Null: every today-scheduled dose qualifies. A MedLog within
  /// [dose-30min, dose+4h] suppresses the dose either way.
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

  /// Lexicographic compare on ISO-8601 is monotonic — doubles as chronological.
  List<MedLogEntity> listMedLogs({DateTime? since}) {
    if (since == null) return medLogBox.getAll();
    return medLogBox
        .query(MedLogEntity_.takenAt.greaterOrEqual(since.toIso8601String()))
        .build()
        .find();
  }
}
