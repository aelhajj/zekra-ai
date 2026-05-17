import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';
import '../tool_state.dart';

String checkMeds(ZekraStore store, OverdueAlertRegistry alerts, DateTime now) {
  final schedules = store.dedupedActiveSchedules();
  if (schedules.isEmpty) {
    return 'STEP=no_meds\n'
        "hint: There are no medication schedules set up yet. Tell the "
        "patient warmly that no medications are tracked and the caregiver "
        "can set them up. Don't list anything.";
  }

  final lines = <String>[];
  for (final sched in schedules) {
    final logs = store.logsForSchedule(sched.uid, todayOnly: true);
    final pastDue = pastDueTimes(sched.times, now);
    final missingTimes = unclaimedPastDueTimes(pastDue, logs, now);
    final outstanding = missingTimes.length;

    final String status;
    if (logs.length >= sched.times.length) {
      // Clear cooldown so a missed next-day dose re-alerts cleanly.
      alerts.clear(sched.uid);
      status = 'TAKEN';
    } else if (outstanding > 0) {
      final missingFrom = missingTimes.first;
      final mins = alerts.minutesSinceMention(sched.uid, now);
      if (mins != null) {
        status = 'OVERDUE since $missingFrom, ALREADY MENTIONED $mins min ago '
            '(reply briefly only if the patient asks; do not re-nudge)';
      } else {
        alerts.mark(sched.uid, now);
        status = 'OVERDUE since $missingFrom, NOT YET TAKEN';
      }
    } else {
      status = 'PENDING (not yet due)';
    }
    lines.add(
        '- ${sched.medication} ${sched.dosage} at ${sched.times.join(', ')}, $status');
  }

  return "STEP=meds\n"
      "today:\n${lines.join('\n')}\n"
      "hint: For each line, decode the status into natural English using "
      "the ACTUAL med name and time from the line above (don't print the "
      "literal words 'med' or 'time'). TAKEN → 'you've already taken your "
      "donepezil this morning'. PENDING → 'your donepezil's next dose is "
      "at 8 PM'. OVERDUE NOT YET TAKEN → gentle reminder. OVERDUE ALREADY "
      "MENTIONED → very brief, no nag. Use natural time (8 AM, not 08:00). "
      "Don't use the words PENDING / TAKEN / OVERDUE in your reply.";
}

String todaySummary(ZekraStore store, OverdueAlertRegistry alerts, DateTime now) {
  final parts = <String>[];

  // Parse the stored ISO string rather than substring-match `YYYY-MM-DD` so
  // a malformed `eventDate` is dropped instead of slicing into garbage.
  final dayStartForEvents = DateTime(now.year, now.month, now.day);
  final dayEndForEvents = dayStartForEvents.add(const Duration(days: 1));
  final events = store.listEvents().where((e) {
    final dt = DateTime.tryParse(e.eventDate)?.toLocal();
    if (dt == null) return false;
    return !dt.isBefore(dayStartForEvents) && dt.isBefore(dayEndForEvents);
  }).toList()
    ..sort((a, b) => a.eventDate.compareTo(b.eventDate));
  if (events.isNotEmpty) {
    final lines = events.map((e) {
      final dt = DateTime.tryParse(e.eventDate)?.toLocal();
      final time = dt == null
          ? ''
          : '${dt.hour.toString().padLeft(2, '0')}:'
              '${dt.minute.toString().padLeft(2, '0')}';
      final who = e.person.target?.name;
      final whoSuffix = who != null && who.isNotEmpty ? ' with $who' : '';
      return '  - ${e.title}${time.isNotEmpty ? ' at $time' : ''}$whoSuffix';
    });
    parts.add('On your calendar today:\n${lines.join('\n')}');
  }

  // Filter to today only, `pendingOnly: true` returns the full 14-day
  // materialized window for med reminders, which would repeat each dose 15x.
  final dayStart = DateTime(now.year, now.month, now.day);
  final dayEnd = dayStart.add(const Duration(days: 1));
  final reminders = store.listReminders(pendingOnly: true).where((r) {
    final triggerAt = r.triggerAt;
    if (triggerAt == null) return true;
    final trigger = DateTime.tryParse(triggerAt)?.toLocal();
    if (trigger == null) return false;
    return !trigger.isBefore(dayStart) && trigger.isBefore(dayEnd);
  }).toList();
  if (reminders.isNotEmpty) {
    parts.add(
        'Due today:\n${reminders.map((r) => '  - ${formatReminder(r)}').join('\n')}');
  }

  final schedules = store.dedupedActiveSchedules();
  final freshOverdue = <String>[];
  final mentionedOverdue = <String>[];
  final upcomingToday = <String>[];
  for (final sched in schedules) {
    final pastDue = pastDueTimes(sched.times, now);
    final logs = store.logsForSchedule(sched.uid, todayOnly: true);
    final missingTimes = unclaimedPastDueTimes(pastDue, logs, now);
    final outstanding = missingTimes.length;

    final upcomingTimes = sched.times.where((t) => !pastDue.contains(t)).toList();
    if (upcomingTimes.isNotEmpty) {
      upcomingToday.add(
        '  - ${sched.medication} ${sched.dosage} '
        'at ${upcomingTimes.join(', ')}',
      );
    }

    if (outstanding <= 0) {
      if (logs.length >= sched.times.length) alerts.clear(sched.uid);
      continue;
    }
    final missingFrom = missingTimes.first;
    final mins = alerts.minutesSinceMention(sched.uid, now);
    if (mins != null) {
      mentionedOverdue.add(
        '  - ${sched.medication} ${sched.dosage} '
        'at $missingFrom, ALREADY MENTIONED $mins min ago',
      );
    } else {
      freshOverdue.add(
        '  - ${sched.medication} ${sched.dosage} '
        'at $missingFrom, NOT YET TAKEN (still pending)',
      );
      alerts.mark(sched.uid, now);
    }
  }
  if (freshOverdue.isNotEmpty) {
    parts.add(
      "Doses you have NOT taken yet today (the patient still needs to "
      "take these, confirm with them, do not say they're done):\n"
      "${freshOverdue.join('\n')}",
    );
  }
  if (mentionedOverdue.isNotEmpty) {
    parts.add(
      "Already-mentioned overdue doses (do NOT re-nudge unless the "
      "patient asks):\n${mentionedOverdue.join('\n')}",
    );
  }
  if (upcomingToday.isNotEmpty) {
    parts.add(
      "Doses still upcoming today (not yet due, do NOT claim they were "
      "taken; mention only if asked about today's plan):\n"
      "${upcomingToday.join('\n')}",
    );
  }

  if (parts.isEmpty) {
    return "STEP=nothing_today\n"
        "hint: A quiet day, no events, reminders, or due meds. Say so "
        "warmly: 'It's a quiet day, nothing scheduled.' / 'Your day is "
        "clear.' Don't fabricate items.";
  }
  return "STEP=today\n${parts.join('\n\n')}\n\n"
      "hint: Summarise the day in plain natural language. Mention scheduled "
      "events first if any, then due reminders, then medications. Use "
      "natural time format (10 AM, not 10:00). Keep it short, 2-3 "
      "sentences. If there are overdue medications, mention them gently "
      "but don't sound alarmed.";
}

/// Stamped with `confirmedBy: 'patient_verbal'` so caregiver adherence
/// rollups can distinguish chat-confirmed from tap-confirmed doses.
Future<String> logDoseTaken(
  ZekraStore store,
  String medicationFilter,
  OverdueAlertRegistry alerts,
  DateTime now, {
  NotificationScheduler? scheduler,
}) async {
  final allActive = store.dedupedActiveSchedules();
  final List<MedScheduleEntity> targets;
  if (medicationFilter.isEmpty) {
    targets = allActive;
  } else {
    // Tolerant matching: model may pass the patient's full phrasing
    // ("the tamsulosin one", "my donepezil pill"). Strip filler words +
    // check for any token overlap with active medication names.
    const filler = {
      'the', 'my', 'a', 'an', 'one', 'pill', 'pills', 'dose', 'tablet',
      'tablets', 'meds', 'medication', 'medicine', 'mg', 'morning',
      'evening', 'night', 'noon', 'this', 'that', 'just', 'i', 'took',
    };
    Set<String> tokens(String s) => s
        .toLowerCase()
        .split(RegExp(r"[^a-z0-9]+"))
        .where((w) => w.isNotEmpty && !filler.contains(w))
        .toSet();
    final needleTokens = tokens(medicationFilter);
    targets = allActive.where((s) {
      final medTokens = tokens(s.medication);
      if (needleTokens.isEmpty) return false;
      // Match if any non-filler token from the needle appears in the
      // medication name (catches "the tamsulosin one" → matches "tamsulosin").
      return needleTokens.any((t) => medTokens.contains(t));
    }).toList();
    if (targets.isEmpty) {
      final active =
          allActive.map((s) => '- ${s.medication} ${s.dosage}').join('\n');
      final activeLine =
          active.isEmpty ? '(no active medications)' : '\n$active';
      return 'STEP=unknown_med\nmedication: $medicationFilter\n'
          'active:$activeLine\n'
          "hint: The medication name the patient mentioned doesn't match "
          "any active prescription. Do NOT log it, there's no schedule to "
          "log against. Gently ask if they meant one of the active "
          "medications above, OR if it sounds non-medication ('I took a "
          "walk', 'I had my coffee'), acknowledge warmly without trying to "
          "log anything. Never say 'noted' or 'logged'.";
    }
  }

  final logged = <String>[];
  for (final schedule in targets) {
    final unverified = store.claimableDosesToday(schedule)..sort();
    if (unverified.isEmpty) continue;
    // Pick the most-recent past dose if any, else the next upcoming, 
    // covers the early case ("just took my 9am at 8:45") too.
    final pastDue = unverified.where((d) => !d.isAfter(now)).toList();
    final scheduledFor = pastDue.isNotEmpty ? pastDue.last : unverified.first;
    await store.putMedLog(
      MedLogEntity(
        uid: 'ml_${now.millisecondsSinceEpoch}_${schedule.uid}',
        takenAt: scheduledFor.toIso8601String(),
        confirmedBy: 'patient_verbal',
      ),
      schedule: schedule,
      scheduler: scheduler,
    );
    alerts.clear(schedule.uid);
    logged.add('${schedule.medication} ${schedule.dosage}');
  }

  if (logged.isEmpty) {
    return 'STEP=nothing_due\n'
        "hint: The medication exists but no dose was due in the claim "
        "window. NEVER silently confirm a second dose. NEVER quiz the "
        "patient ('did you just take another?', 'are you sure?'); quizzing "
        "is a doctrine violation. Instead: state the conflict factually "
        "and offer to loop in the caregiver. Example: 'Your donepezil is "
        "already logged for today. Want me to check in with [caregiver "
        "name] to be sure?' If it's upcoming, say the actual next dose "
        "time using the medication name from the claim. Don't print the "
        "literal words 'med', 'noted', or 'logged'.";
  }
  return 'STEP=logged\n'
      'medications: ${logged.join('; ')}\n'
      "hint: Dose recorded. Acknowledge briefly using the actual medication "
      "name (e.g. 'Got it, glad you took your donepezil' / 'OK, your "
      "donepezil is in.'). Don't print the literal word 'med' / 'logged' / "
      "'noted'.";
}

/// Returns past-due scheduled times (HH:mm) that have NO matching MedLog in
/// the [-30min, +4h] claim window, mirrors `_pendingDosesToday`'s alignment
/// so a noon-then-8am log order doesn't hide the 8am gap.
List<String> unclaimedPastDueTimes(
  List<String> pastDue,
  List<MedLogEntity> logs,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  final logTimes = logs
      .map((l) => DateTime.tryParse(l.takenAt))
      .whereType<DateTime>()
      .toList();
  final unclaimed = <String>[];
  for (final timeStr in pastDue) {
    final parts = timeStr.split(':');
    if (parts.length < 2) continue;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) continue;
    final dose = today.add(Duration(hours: hour, minutes: minute));
    final earliest = dose.subtract(const Duration(minutes: 30));
    final latest = dose.add(const Duration(hours: 4));
    final claimed = logTimes.any(
        (t) => !t.isBefore(earliest) && !t.isAfter(latest));
    if (!claimed) unclaimed.add(timeStr);
  }
  return unclaimed;
}

List<String> pastDueTimes(List<String> times, DateTime now) {
  final past = <String>[];
  for (final t in times) {
    final parts = t.split(':');
    if (parts.length < 2) continue;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) continue;
    final scheduled = DateTime(now.year, now.month, now.day, hour, minute);
    if (!scheduled.isAfter(now)) past.add(t);
  }
  return past;
}

String formatReminder(ReminderEntity r) {
  final when = r.triggerAt != null
      ? (DateTime.tryParse(r.triggerAt!)
              ?.toLocal()
              .toIso8601String()
              .substring(11, 16) ??
          'anytime')
      : 'anytime';
  final body = r.content.isNotEmpty ? ', ${r.content}' : '';
  var suffix = '';
  if (r.medSchedule.targetId != 0) suffix = ' (medication)';
  if (r.event.targetId != 0) suffix = ' (event)';
  return '$when: ${r.title}$body$suffix';
}
