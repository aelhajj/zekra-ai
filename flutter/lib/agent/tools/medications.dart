import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';
import '../tool_state.dart';

/// `check_meds` — today's medication status, one line per active schedule.
String checkMeds(ZekraStore store, OverdueAlertRegistry alerts, DateTime now) {
  final schedules = dedupedActiveSchedules(store);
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
    final outstanding = pastDue.length - logs.length;

    final String status;
    if (logs.length >= sched.times.length) {
      // Whole day's doses are accounted for. Clear the cooldown so a missed
      // *next-day* dose re-alerts cleanly rather than carrying yesterday's
      // mention forward.
      alerts.clear(sched.uid);
      status = 'TAKEN';
    } else if (outstanding > 0) {
      final missingFrom = pastDue[pastDue.length - outstanding];
      final mins = alerts.minutesSinceMention(sched.uid, now);
      if (mins != null) {
        status = 'OVERDUE since $missingFrom — ALREADY MENTIONED $mins min ago '
            '(reply briefly only if the patient asks; do not re-nudge)';
      } else {
        alerts.mark(sched.uid, now);
        status = 'OVERDUE since $missingFrom — NOT YET TAKEN';
      }
    } else {
      status = 'PENDING (not yet due)';
    }
    lines.add(
        '- ${sched.medication} ${sched.dosage} at ${sched.times.join(', ')} — $status');
  }

  return "STEP=meds\n"
      "today:\n${lines.join('\n')}\n"
      "hint: For each line, decode the status: TAKEN → 'you've already "
      "taken it'; PENDING → 'your next dose is at <time>'; OVERDUE NOT "
      "YET TAKEN → gently remind ('your <med> was due at <time>, want to "
      "take it now?'); OVERDUE ALREADY MENTIONED → very brief, no nag "
      "('your <med> is still due if you'd like'). Use natural time format "
      "(8 AM, not 08:00).";
}

/// `today_summary` — events on the calendar, due reminders, overdue meds.
String todaySummary(ZekraStore store, OverdueAlertRegistry alerts, DateTime now) {
  final parts = <String>[];

  // Events on the calendar today — surface them so "what's on my calendar"
  // and "what's on for today" hit real data instead of the model improvising.
  // Parse the stored ISO string rather than substring-match `YYYY-MM-DD`
  // so a malformed `eventDate` is dropped instead of slicing into garbage.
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

  // Only surface reminders triggering today — `listReminders(pendingOnly: true)`
  // returns the full pending tail, including the 14-day materialized window for
  // medication-linked reminders, which would otherwise repeat the same dose 15x
  // under "Due today".
  final dayStart = DateTime(now.year, now.month, now.day);
  final dayEnd = dayStart.add(const Duration(days: 1));
  final reminders = store.listReminders(pendingOnly: true).where((r) {
    final triggerAt = r.triggerAt;
    if (triggerAt == null) return true; // anytime → always today
    final trigger = DateTime.tryParse(triggerAt)?.toLocal();
    if (trigger == null) return false;
    return !trigger.isBefore(dayStart) && trigger.isBefore(dayEnd);
  }).toList();
  if (reminders.isNotEmpty) {
    parts.add(
        'Due today:\n${reminders.map((r) => '  - ${formatReminder(r)}').join('\n')}');
  }

  final schedules = dedupedActiveSchedules(store);
  final freshOverdue = <String>[];
  final mentionedOverdue = <String>[];
  final upcomingToday = <String>[];
  for (final sched in schedules) {
    final pastDue = pastDueTimes(sched.times, now);
    final logs = store.logsForSchedule(sched.uid, todayOnly: true);
    final outstanding = pastDue.length - logs.length;

    final upcomingTimes = sched.times.where((t) => !pastDue.contains(t)).toList();
    if (upcomingTimes.isNotEmpty) {
      upcomingToday.add(
        '  - ${sched.medication} ${sched.dosage} '
        'at ${upcomingTimes.join(', ')}',
      );
    }

    if (outstanding <= 0) {
      // All past-due slots covered → clear the cooldown so a *next* missed
      // dose alerts fresh rather than under the previous mention's shadow.
      if (logs.length >= sched.times.length) alerts.clear(sched.uid);
      continue;
    }
    final missingFrom = pastDue[pastDue.length - outstanding];
    final mins = alerts.minutesSinceMention(sched.uid, now);
    if (mins != null) {
      mentionedOverdue.add(
        '  - ${sched.medication} ${sched.dosage} '
        'at $missingFrom — ALREADY MENTIONED $mins min ago',
      );
    } else {
      freshOverdue.add(
        '  - ${sched.medication} ${sched.dosage} '
        'at $missingFrom — NOT YET TAKEN (still pending)',
      );
      alerts.mark(sched.uid, now);
    }
  }
  if (freshOverdue.isNotEmpty) {
    parts.add(
      "Doses you have NOT taken yet today (the patient still needs to "
      "take these — confirm with them, do not say they're done):\n"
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
      "Doses still upcoming today (not yet due — do NOT claim they were "
      "taken; mention only if asked about today's plan):\n"
      "${upcomingToday.join('\n')}",
    );
  }

  if (parts.isEmpty) {
    return "STEP=nothing_today\n"
        "hint: A quiet day — no events, reminders, or due meds. Say so "
        "warmly: 'It's a quiet day, nothing scheduled.' / 'Your day is "
        "clear.' Don't fabricate items.";
  }
  return "STEP=today\n${parts.join('\n\n')}\n\n"
      "hint: Summarise the day in plain natural language. Mention scheduled "
      "events first if any, then due reminders, then medications. Use "
      "natural time format (10 AM, not 10:00). Keep it short — 2-3 "
      "sentences. If there are overdue medications, mention them gently "
      "but don't sound alarmed.";
}

/// `log_dose_taken` — patient verbally confirmed taking their meds; treat as
/// authoritative and write a MedLog row for every overdue dose today (or just
/// the matching medication if a name was mentioned). Stamped with
/// `confirmedBy: 'patient_verbal'` so caregiver adherence rollups can
/// distinguish a tap-confirmed dose from a chat-confirmed one if they need
/// to weight reliability differently later.
Future<String> logDoseTaken(
  ZekraStore store,
  String medicationFilter,
  OverdueAlertRegistry alerts,
  DateTime now, {
  NotificationScheduler? scheduler,
}) async {
  final allActive = dedupedActiveSchedules(store);
  final List<MedScheduleEntity> targets;
  if (medicationFilter.isEmpty) {
    targets = allActive;
  } else {
    final needle = medicationFilter.toLowerCase();
    targets = allActive
        .where((s) => s.medication.toLowerCase().contains(needle))
        .toList();
    if (targets.isEmpty) {
      // Echo the active list so the model can recover: either confirm with the
      // patient ("Do you mean Vyvanse?") or — if the patient was talking about
      // something non-medication (plants, water, a walk) — back off entirely.
      // Mirror of `mark_reminder_done`'s STEP=unknown_reminder shape.
      final active =
          allActive.map((s) => '- ${s.medication} ${s.dosage}').join('\n');
      final activeLine =
          active.isEmpty ? '(no active medications)' : '\n$active';
      return 'STEP=unknown_med\nmedication: $medicationFilter\n'
          'active:$activeLine\n'
          "hint: The medication name the patient mentioned doesn't match "
          "any active prescription. Do NOT log it — there's no schedule to "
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
    // Pick the slot the patient most likely meant:
    //   - If any dose is past-due → most-recent past slot. Typical case:
    //     patient says "I took them" shortly after the dose was due.
    //   - Otherwise → next upcoming slot today. Catches the early-dose case
    //     ("just took my 9am at 8:45") which previously returned
    //     STEP=nothing_due even though the patient explicitly confirmed it.
    final pastDue = unverified.where((d) => !d.isAfter(now)).toList();
    final DateTime scheduledFor;
    if (pastDue.isNotEmpty) {
      scheduledFor = pastDue.last;
    } else {
      scheduledFor = unverified.first;
    }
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
        "window. Reply warmly and informatively — 'You've already taken "
        "your <med> today' if a recent log exists, or 'Your next <med> "
        "isn't due yet' if it's still upcoming. Don't say 'logged' / "
        "'noted'.";
  }
  return 'STEP=logged\n'
      'medications: ${logged.join('; ')}\n'
      "hint: Dose recorded. Acknowledge briefly and warmly — 'Got it, "
      "I marked your <med>.' / 'Logged your <med> dose.' / 'Glad you "
      "took it.' Don't over-explain or recite the schedule.";
}

// ─── Helpers (also reused by ZekraStore.unverifiedDosesToday-style logic) ────

/// Collapse identical (medication, dosage, times) active schedules into one
/// entry so a caregiver-side dupe doesn't pump 8x the same line into the
/// tool result and overflow the model's KV cache. Patient render does the
/// same dedup; keeping them aligned matters because the model's view of
/// "what's outstanding" must match the patient's home page.
///
/// Keys off `s.times` (the canonical list) rather than the persisted
/// `timesJson` blob so a stale serialization can't cause the dedup hash to
/// diverge from what gets rendered downstream.
List<MedScheduleEntity> dedupedActiveSchedules(ZekraStore store) {
  final seen = <String, MedScheduleEntity>{};
  for (final s in store.listActiveSchedules()) {
    final timesKey = (List<String>.from(s.times)..sort()).join(',');
    final key =
        '${s.medication.toLowerCase()}|${s.dosage.toLowerCase()}|$timesKey';
    seen.putIfAbsent(key, () => s);
  }
  return seen.values.toList();
}

/// Return the `HH:MM` slots from [times] that are at or before [now].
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

/// Render a reminder for the today_summary list.
String formatReminder(ReminderEntity r) {
  final when = r.triggerAt != null
      ? (DateTime.tryParse(r.triggerAt!)
              ?.toLocal()
              .toIso8601String()
              .substring(11, 16) ??
          'anytime')
      : 'anytime';
  final body = r.content.isNotEmpty ? ' — ${r.content}' : '';
  var suffix = '';
  if (r.medSchedule.targetId != 0) suffix = ' (medication)';
  if (r.event.targetId != 0) suffix = ' (event)';
  return '$when: ${r.title}$body$suffix';
}
