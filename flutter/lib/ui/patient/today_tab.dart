import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../agent/tool_attachments.dart';
import '../../data/patient_profile_repository.dart';
import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../../services/location_service.dart';
import '../../services/notification_service.dart';
import '../../vision/relations.dart';
import '../shared/gradient_avatar.dart';
import '../shared/theme.dart';
import 'person_detail_screen.dart';

DateTime endOfDay(DateTime day) =>
    DateTime(day.year, day.month, day.day, 23, 59, 59, 999, 999);

// No "did you take it?" state — AD patients can't reliably answer, and a
// false "yes" risks a real overdose.
enum MedDoseState { upcoming, due, late, missed, taken }

class MedDose {
  final MedDoseState state;
  final DateTime scheduledFor;
  final DateTime? takenAt;
  const MedDose({required this.state, required this.scheduledFor, this.takenAt});
}

// Patient view shows every slot for the day so a morning "taken" stays
// visible alongside an evening "due now" — without it, an AD patient who
// confirmed at 8 AM has no proof at 5 PM and may double-dose.
List<MedDose> dosesForToday(
  MedScheduleEntity med,
  List<MedLogEntity> todayLogs, [
  DateTime? clock,
]) {
  final now = clock ?? DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  final doses = <DateTime>[];
  for (final timeStr in med.times) {
    final parts = timeStr.split(':');
    if (parts.length != 2) continue;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) continue;
    doses.add(today.add(Duration(hours: hour, minutes: minute)));
  }
  if (doses.isEmpty) return const [];
  doses.sort();

  final logTimes = todayLogs
      .map((l) => DateTime.tryParse(l.takenAt))
      .whereType<DateTime>()
      .toList()
    ..sort();

  // Claim each log against the closest dose within [dose-30min, dose+4h].
  final usedLogs = <int>{};
  final takenAt = <int, DateTime>{};
  for (var i = 0; i < doses.length; i++) {
    final earliest = doses[i].subtract(const Duration(minutes: 30));
    final latest = doses[i].add(const Duration(hours: 4));
    for (var j = 0; j < logTimes.length; j++) {
      if (usedLogs.contains(j)) continue;
      final t = logTimes[j];
      if (!t.isBefore(earliest) && !t.isAfter(latest)) {
        takenAt[i] = t;
        usedLogs.add(j);
        break;
      }
    }
  }

  final result = <MedDose>[];
  for (var i = 0; i < doses.length; i++) {
    final dose = doses[i];
    if (takenAt.containsKey(i)) {
      result.add(MedDose(
        state: MedDoseState.taken,
        scheduledFor: dose,
        takenAt: takenAt[i],
      ));
      continue;
    }
    final delta = now.difference(dose);
    final MedDoseState state;
    if (delta.isNegative) {
      state = MedDoseState.upcoming;
    } else if (delta <= const Duration(minutes: 30)) {
      state = MedDoseState.due;
    } else if (delta <= const Duration(hours: 6)) {
      state = MedDoseState.late;
    } else {
      state = MedDoseState.missed;
    }
    result.add(MedDose(state: state, scheduledFor: dose));
  }
  return result;
}

String _formatClock(DateTime t) {
  final local = t.toLocal();
  final hour12 = local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
  final minute = local.minute.toString().padLeft(2, '0');
  final ampm = local.hour < 12 ? 'AM' : 'PM';
  return '$hour12:$minute $ampm';
}

// Categorical urgency over numeric relative times — dementia patients cannot
// reliably compute "in 6h 16m". "Soon" / nothing reads as reassurance, not
// arithmetic.
String? _urgencyPrefix(Duration d) {
  final m = d.inMinutes;
  if (m < 60) return 'Soon';
  return null;
}

class TodayTab extends ConsumerStatefulWidget {
  final bool hasFamily;
  final void Function(String?) onTalk;
  final VoidCallback onIdentify;
  final VoidCallback onHelp;

  const TodayTab({
    super.key,
    required this.hasFamily,
    required this.onTalk,
    required this.onIdentify,
    required this.onHelp,
  });

  @override
  ConsumerState<TodayTab> createState() => _TodayTabState();
}

class _TodayTabState extends ConsumerState<TodayTab> {
  static const _locationTtl = Duration(seconds: 60);

  late final ZekraStore _store;
  late final PatientProfileRepository _profileRepo;
  late final LocationService _locationService;
  late Future<String> _locationFuture;
  late Future<double?> _distanceFromHomeFuture;
  DateTime? _lastLocationFetch;

  @override
  void initState() {
    super.initState();
    _store = zekraStore;
    _profileRepo = PatientProfileRepository(_store);
    _locationService = LocationService(_store);
    _locationFuture = _locationService.inferLocation();
    _distanceFromHomeFuture = _locationService.distanceFromHomeKm();
    _lastLocationFetch = DateTime.now();
  }

  Future<void> _refresh() async {
    // 60s TTL keeps the location card stable across rapid pull-to-refresh
    // without a "Loading…" flash, and saves battery.
    final now = DateTime.now();
    if (_lastLocationFetch != null &&
        now.difference(_lastLocationFetch!) < _locationTtl) {
      // Let the spinner animate even when we skip the actual refetch —
      // an immediate return aborts the RefreshIndicator mid-pull.
      await Future.delayed(const Duration(milliseconds: 250));
      return;
    }
    setState(() {
      _locationFuture = _locationService.inferLocation();
      _distanceFromHomeFuture = _locationService.distanceFromHomeKm();
      _lastLocationFetch = now;
    });
  }

  // Excludes medication-category reminders — those already appear in the
  // Medications section; doubling them up reads as "take this now" even
  // when the dose is hours away.
  List<ReminderEntity> _filterTodayReminders(List<ReminderEntity> pending) {
    final cutoff = endOfDay(DateTime.now());
    return pending.where((r) {
      if (r.category == 'medication') return false;
      final triggerAt = r.triggerAt;
      if (triggerAt == null) return true;
      final dt = DateTime.tryParse(triggerAt);
      if (dt == null) return true;
      return !dt.isAfter(cutoff);
    }).toList()
      ..sort(_byTriggerAt);
  }

  static int _byTriggerAt(ReminderEntity a, ReminderEntity b) {
    final at = a.triggerAt;
    final bt = b.triggerAt;
    if (at == null && bt == null) return 0;
    if (at == null) return 1;
    if (bt == null) return -1;
    return at.compareTo(bt);
  }

  List<EventEntity> _filterTodayEvents(List<EventEntity> events) {
    final todayPrefix = DateTime.now().toIso8601String().substring(0, 10);
    return events.where((e) => e.eventDate.startsWith(todayPrefix)).toList()
      ..sort((a, b) => a.eventDate.compareTo(b.eventDate));
  }

  String _eventsHeader(List<EventEntity> events) {
    final anyPerson = events.any((e) => e.person.target != null);
    return anyPerson ? "Who's with you today" : 'Events today';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final pendingReminders =
        ref.watch(pendingRemindersProvider).value ?? const [];
    final activeMeds =
        ref.watch(activeMedSchedulesProvider).value ?? const [];
    final allEvents = ref.watch(allEventsProvider).value ?? const [];
    // Watch log box so a new MedLog forces rebuild — logsForSchedule is a
    // one-shot read.
    ref.watch(allMedLogsProvider);

    final reminders = _filterTodayReminders(pendingReminders);
    final events = _filterTodayEvents(allEvents);
    final dedupedMeds = <String, MedScheduleEntity>{};
    for (final med in activeMeds) {
      // Sort times so ["08:00","20:00"] and ["20:00","08:00"] dedupe the same.
      final sortedTimes = [...med.times]..sort();
      final key =
          '${med.medication.toLowerCase()}|${med.dosage.toLowerCase()}|${sortedTimes.join(",")}';
      dedupedMeds.putIfAbsent(key, () => med);
    }
    final medsToday = <(MedScheduleEntity, List<MedDose>)>[];
    for (final med in dedupedMeds.values) {
      final logs = _store.logsForSchedule(med.uid, todayOnly: true);
      final allDoses = dosesForToday(med, logs);
      // Patient view hides missed doses — "never quiz, just tell". Caregiver
      // still sees them via the Unverified panel on the Meds screen.
      final doses = allDoses.where((d) => d.state != MedDoseState.missed).toList();
      if (doses.isNotEmpty) medsToday.add((med, doses));
    }
    final isEmpty = reminders.isEmpty && medsToday.isEmpty && events.isEmpty;

    final sectionPad = const EdgeInsets.symmetric(horizontal: 24);
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            // Top action tiles — scrollable items at the head of the list so
            // the user can always swipe back up to them, instead of being
            // pinned outside the scroll region (which traps scroll at the
            // first section header).
            _TalkTile(onTranscript: widget.onTalk)
                .animate()
                .fadeIn(duration: 350.ms)
                .slideY(
                  begin: 0.08,
                  end: 0,
                  duration: 350.ms,
                  curve: Curves.easeOutCubic,
                ),
            if (widget.hasFamily)
              _ActionTile(
                icon: PhosphorIconsDuotone.camera,
                label: "Who's with me?",
                description: 'Snap a photo and I’ll tell you',
                tint: const Color(0xFFB8CFEA),
                onTap: widget.onIdentify,
              ).animate().fadeIn(delay: 100.ms, duration: 350.ms).slideY(
                    begin: 0.08,
                    end: 0,
                    delay: 100.ms,
                    duration: 350.ms,
                    curve: Curves.easeOutCubic,
                  ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: OutlinedButton.icon(
                onPressed: widget.onHelp,
                icon: Icon(PhosphorIconsDuotone.shieldCheck,
                    size: 22, color: const Color(0xFF8A6E9C)),
                label: const Text(
                  'I need help',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF8A6E9C),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  side: const BorderSide(color: Color(0xFFC7B2D8), width: 1.5),
                ),
              ),
            ).animate().fadeIn(delay: 180.ms, duration: 350.ms),
            const SizedBox(height: 16),
            Padding(
              padding: sectionPad,
              child: Text('Your Day', style: theme.textTheme.headlineMedium),
            ),
            gapSmall,
            Padding(
              padding: sectionPad,
              child: _LocationCard(
                locationFuture: _locationFuture,
                distanceFuture: _distanceFromHomeFuture,
                homeAddress: _profileRepo.get()?.homeAddress ?? '',
              ),
            ),
            gapMedium,

            if (isEmpty) ...[
              const SizedBox(height: 48),
              Icon(PhosphorIconsDuotone.sunHorizon, size: 80, color: colors.outlineVariant),
              gapMedium,
              Text(
                'Nothing scheduled for today',
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],

            if (medsToday.isNotEmpty) ...[
              Padding(
                padding: sectionPad,
                child: _SectionHeader(
                  icon: PhosphorIconsDuotone.pill,
                  title: 'Medications',
                ),
              ),
              gapSmall,
              for (final pair in medsToday)
                Padding(
                  padding: sectionPad,
                  child: _MedCard(
                    med: pair.$1,
                    doses: pair.$2,
                    store: _store,
                    onChanged: _refresh,
                  ),
                ),
              gapMedium,
            ],

            if (reminders.isNotEmpty) ...[
              Padding(
                padding: sectionPad,
                child: _SectionHeader(
                  icon: PhosphorIconsDuotone.bellRinging,
                  title: 'Reminders',
                ),
              ),
              gapSmall,
              for (final reminder in reminders)
                Padding(
                  padding: sectionPad,
                  child: _ReminderCard(
                    reminder: reminder,
                    store: _store,
                    onChanged: _refresh,
                  ),
                ),
              gapMedium,
            ],

            if (events.isNotEmpty) ...[
              Padding(
                padding: sectionPad,
                child: _SectionHeader(
                  icon: PhosphorIconsDuotone.calendarDots,
                  title: _eventsHeader(events),
                ),
              ),
              gapSmall,
              Builder(builder: (_) {
                final graph = _store.relationGraphSnapshot();
                return Padding(
                  padding: sectionPad,
                  child: Column(
                    children: [
                      for (final event in events)
                        _EventCard(event: event, graph: graph),
                    ],
                  ),
                );
              }),
              gapMedium,
            ],
          ],
        ),
      ),
    );
  }

}

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  const _SectionHeader({required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 24, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text(title, style: theme.textTheme.titleLarge),
      ],
    );
  }
}

// Tap "Taken" stamps the MedLog at the scheduled dose time, not now —
// keeps adherence stats aligned with the dose the patient meant to confirm.
class _MedCard extends StatelessWidget {
  final MedScheduleEntity med;
  final List<MedDose> doses;
  final ZekraStore store;
  final VoidCallback onChanged;
  const _MedCard({
    required this.med,
    required this.doses,
    required this.store,
    required this.onChanged,
  });

  Future<void> _confirmTaken(BuildContext context, MedDose dose) async {
    HapticFeedback.lightImpact();
    final obxId = await store.putMedLog(
      MedLogEntity(
        uid: 'ml_${DateTime.now().millisecondsSinceEpoch}',
        takenAt: dose.scheduledFor.toIso8601String(),
        confirmedBy: 'patient',
      ),
      schedule: med,
      scheduler: NotificationService.instance,
    );
    debugPrint(
      'today_tab: tapped Taken on ${med.medication} ${med.dosage} '
      'dose@${dose.scheduledFor.toIso8601String()} → MedLog obxId=$obxId',
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.medication, size: 28, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '${med.medication} — ${med.dosage}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final dose in doses)
              _MedDoseRow(
                med: med,
                dose: dose,
                onTaken: () => _confirmTaken(context, dose),
              ),
          ],
        ),
      ),
    );
  }
}

/// Single dose-slot row inside a [_MedCard]. Visual emphasis follows
/// [dose.state]: actionable states (due / late) are bold + buttoned;
/// resolved states (taken / missed) are quiet so the patient sees them as
/// historical reassurance rather than as something to act on.
class _MedDoseRow extends StatelessWidget {
  final MedScheduleEntity med;
  final MedDose dose;
  final VoidCallback onTaken;
  const _MedDoseRow({required this.med, required this.dose, required this.onTaken});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clock = _formatClock(dose.scheduledFor);

    final IconData icon;
    final Color iconColor;
    final String message;
    final bool faded;
    final bool showButton;

    switch (dose.state) {
      case MedDoseState.upcoming:
        icon = Icons.schedule;
        iconColor = colors.outline;
        final urgency = _urgencyPrefix(dose.scheduledFor.difference(DateTime.now()));
        message = urgency == null ? 'At $clock' : '$urgency — $clock';
        faded = true;
        showButton = false;
        break;
      case MedDoseState.due:
        icon = Icons.notifications_active;
        iconColor = colors.primary;
        message = 'Time to take it — $clock';
        faded = false;
        showButton = true;
        break;
      case MedDoseState.late:
        icon = Icons.warning_amber_rounded;
        iconColor = colors.tertiary;
        message = 'Running late — was due at $clock';
        faded = false;
        showButton = true;
        break;
      case MedDoseState.missed:
        icon = Icons.do_not_disturb_on_outlined;
        iconColor = colors.outline;
        message = 'Missed — was at $clock';
        faded = true;
        showButton = false;
        break;
      case MedDoseState.taken:
        icon = Icons.check_circle;
        iconColor = colors.primary;
        final loggedAt = dose.takenAt == null ? clock : _formatClock(dose.takenAt!);
        message = 'Taken at $loggedAt';
        faded = true;
        showButton = false;
        break;
    }

    final textStyle = theme.textTheme.bodyLarge?.copyWith(
      color: faded ? colors.onSurfaceVariant : colors.onSurface,
    );

    final iconAndText = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, size: 24, color: iconColor),
        const SizedBox(width: 12),
        Expanded(child: Text(message, style: textStyle)),
      ],
    );
    final takenButton = showButton
        ? Semantics(
            label: 'Mark ${med.medication} as taken',
            child: FilledButton(
              onPressed: onTaken,
              child: const Text('Taken'),
            ),
          )
        : null;

    return Semantics(
      label: '${med.medication} ${med.dosage}, $message',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 380;
            if (takenButton == null) return iconAndText;
            if (compact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  iconAndText,
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: takenButton),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: iconAndText),
                const SizedBox(width: 12),
                takenButton,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  final ReminderEntity reminder;
  final ZekraStore store;
  final VoidCallback onChanged;
  const _ReminderCard({required this.reminder, required this.store, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      child: Semantics(
        label: 'Reminder: ${reminder.title}',
        child: ListTile(
          leading: Icon(Icons.assignment, size: 28, color: colors.primary),
          title: Text(reminder.title, style: theme.textTheme.titleMedium),
          subtitle: reminder.content.isNotEmpty
              ? Text(reminder.content, style: theme.textTheme.bodyMedium)
              : null,
          trailing: Semantics(
            label: 'Mark reminder done',
            child: IconButton(
              onPressed: () async {
                await store.markReminderDone(
                  reminder.uid,
                  scheduler: NotificationService.instance,
                );
                onChanged();
              },
              icon: Icon(Icons.check, size: 28, color: colors.primary),
            ),
          ),
        ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  final EventEntity event;
  final RelationGraphSnapshot graph;
  const _EventCard({required this.event, required this.graph});

  String _formatTime() {
    final parsed = DateTime.tryParse(event.eventDate)?.toLocal();
    if (parsed == null) return '';
    final hasTime = parsed.hour != 0 || parsed.minute != 0;
    if (!hasTime) return '';
    final hour12 = parsed.hour == 0
        ? 12
        : (parsed.hour > 12 ? parsed.hour - 12 : parsed.hour);
    final ampm = parsed.hour < 12 ? 'AM' : 'PM';
    final minute = parsed.minute.toString().padLeft(2, '0');
    return '$hour12:$minute $ampm';
  }

  void _openPersonProfile(
    BuildContext context,
    PersonEntity person,
    String? relation,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PersonDetailScreen(
          attachment: PersonAttachment(
            personUid: person.uid,
            personName: person.name,
            personRelation: (relation == null || relation == 'unknown')
                ? null
                : relation,
            personDescription: person.description,
            photoPaths: const [],
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final person = event.person.target;
    final time = _formatTime();
    final relation = person == null
        ? null
        : composeNarrativeRelation(person.uid, graph);

    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(event.title, style: theme.textTheme.headlineMedium),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (time.isNotEmpty)
                _DetailRow(
                  icon: Icons.access_time,
                  label: 'Time',
                  value: time,
                  colors: colors,
                  theme: theme,
                ),
              if (person != null) ...[
                _DetailRow(
                  icon: Icons.person,
                  label: 'With',
                  value: person.name,
                  colors: colors,
                  theme: theme,
                ),
                if (relation != null &&
                    relation != 'unknown' &&
                    relation != 'you')
                  _DetailRow(
                    icon: Icons.favorite_border,
                    label: 'Relation',
                    value: relation,
                    colors: colors,
                    theme: theme,
                  ),
              ],
              if (event.location != null && event.location!.isNotEmpty)
                _DetailRow(
                  icon: Icons.place,
                  label: 'Location',
                  value: event.location!,
                  colors: colors,
                  theme: theme,
                ),
              if (event.description != null && event.description!.isNotEmpty)
                _DetailRow(
                  icon: Icons.notes,
                  label: 'Description',
                  value: event.description!,
                  colors: colors,
                  theme: theme,
                ),
              if (event.eventType.isNotEmpty)
                _DetailRow(
                  icon: Icons.label_outline,
                  label: 'Type',
                  value: event.eventType,
                  colors: colors,
                  theme: theme,
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final person = event.person.target;
    final time = _formatTime();
    final relation = person == null
        ? null
        : composeNarrativeRelation(person.uid, graph);

    final semanticParts = <String>[
      'Event: ${event.title}',
      if (time.isNotEmpty) 'at $time',
      if (person != null) 'with ${person.name}',
      if (relation != null && relation != 'unknown') relation,
    ];

    return Card(
      child: InkWell(
        onTap: person != null
            ? () => _openPersonProfile(context, person, relation)
            : () => _showDetails(context),
        borderRadius: BorderRadius.circular(16),
        child: Semantics(
          label: semanticParts.join(', '),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (person != null)
                  GradientAvatar(seed: person.name, size: 56)
                else
                  Icon(Icons.calendar_today, size: 32, color: colors.tertiary),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (person != null)
                        Text(person.name, style: theme.textTheme.titleLarge)
                      else
                        Text(event.title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      if (person != null) ...[
                        if (relation != null &&
                            relation != 'unknown' &&
                            relation != 'you')
                          Text(
                            relation,
                            style: theme.textTheme.bodyMedium
                                ?.copyWith(color: colors.primary),
                          ),
                        Text(
                          time.isEmpty
                              ? event.title
                              : '$time — ${event.title}',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ] else if (time.isNotEmpty)
                        Text(time, style: theme.textTheme.bodyMedium)
                      else
                        Text(
                          event.description ?? event.eventType,
                          style: theme.textTheme.bodyMedium,
                        ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 24, color: colors.outlineVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final ColorScheme colors;
  final ThemeData theme;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.colors,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: colors.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
                const SizedBox(height: 2),
                Text(value, style: theme.textTheme.bodyLarge),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LocationCard extends StatelessWidget {
  final Future<String> locationFuture;
  final Future<double?> distanceFuture;
  final String homeAddress;

  const _LocationCard({
    required this.locationFuture,
    required this.distanceFuture,
    required this.homeAddress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Soft lavender card with deep purple text — friendlier than the
    // saturated primaryContainer; reads as a comforting note rather than an
    // alert, and stays in the brand purple/blue palette.
    const cardColor = Color(0xFFEDE4F8);
    const textColor = Color(0xFF43135A);
    const accentColor = Color(0xFF6B4E8C);
    return FutureBuilder<String>(
      future: locationFuture,
      builder: (context, locationSnapshot) => FutureBuilder<double?>(
        future: distanceFuture,
        builder: (context, distanceSnapshot) {
          final (leadIn, label) =
              _labelFor(locationSnapshot, distanceSnapshot.data);
          // Sentinel from _labelFor — unknown location AND unknown distance.
          // Hide the card entirely; showing "Somewhere new" implies the
          // patient is lost (Kitwood: intimidation).
          if (leadIn.isEmpty && label.isEmpty) {
            return const SizedBox.shrink();
          }
          final showLeadIn = leadIn;
          final showLabel = label;
          return Card(
            color: cardColor,
            elevation: 0,
            child: InkWell(
              onTap: () => _openDirectionsHome(homeAddress),
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.place, size: 32, color: accentColor),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            showLeadIn,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: textColor.withValues(alpha: 0.7),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            showLabel,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: textColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.directions, size: 28, color: accentColor),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Returns `(leadIn, label)` — the small grey label above and the big
  /// reassuring title below. We deliberately avoid raw street addresses
  /// like "1630 Avenue Lincoln" on the patient home: those land as
  /// arbitrary numbers to someone who's already disoriented. A named POI
  /// (café, park, hospital) is meaningful; everything else reads better
  /// as "Somewhere new, close to home" with distance context softening
  /// the unknown-place feeling.
  static (String, String) _labelFor(
    AsyncSnapshot<String> snapshot,
    double? distanceKm,
  ) {
    if (snapshot.connectionState != ConnectionState.done) {
      return ('Right now', 'Locating…');
    }
    final value = snapshot.data ?? 'unknown';
    final isKnown = value.isNotEmpty && value != 'unknown';
    if (isKnown) {
      return ('You are at', value);
    }
    // Unknown place: phrase it softly with distance context if we have it.
    // For the no-distance branch we DON'T fall back to "Somewhere new" —
    // that reads as "you are lost" to a disoriented patient (Kitwood's
    // malignant social psychology: intimidation). Caller filters the card
    // out entirely instead — see [_LocationCard.build].
    if (distanceKm != null) {
      if (distanceKm < 0.5) {
        return ('Right now', 'Near home');
      }
      if (distanceKm < 3) {
        return ('Right now', 'Close to home');
      }
      if (distanceKm < 15) {
        return ('Right now', 'A short way from home');
      }
      return ('Right now', 'A bit far from home — heading back');
    }
    // No location AND no distance. Sentinel; the card hides itself.
    return ('', '');
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback onTap;
  final Color tint;

  const _ActionTile({
    required this.icon,
    required this.label,
    required this.description,
    required this.onTap,
    required this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final iconFg =
        ThemeData.estimateBrightnessForColor(tint) == Brightness.dark
            ? Colors.white
            : colors.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: tint,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, size: 28, color: iconFg),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          )),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TalkTile extends StatelessWidget {
  final void Function(String transcript) onTranscript;
  const _TalkTile({required this.onTranscript});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const label = 'Tap to talk';
    const gradientColors = [Color(0xFF6E4D8A), Color(0xFF8B6BA8)];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        elevation: 2,
        shadowColor: gradientColors.first.withValues(alpha: 0.25),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: gradientColors,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: InkWell(
            onTap: () {
              HapticFeedback.mediumImpact();
              onTranscript('');
            },
            child: Semantics(
              button: true,
              label: 'Tap to talk to Zekra',
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
                child: Row(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.mic_none,
                        size: 32,
                        color: colors.onPrimary,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.headlineMedium
                            ?.copyWith(color: colors.onPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Launches the platform Maps app with driving directions to [destination].
/// Address strings are geocoded server-side by Apple/Google Maps — no need
/// to store coordinates for the patient's home.
Future<void> _openDirectionsHome(String destination) async {
  final encoded = Uri.encodeComponent(destination);
  final uri = Platform.isIOS
      ? Uri.parse('http://maps.apple.com/?daddr=$encoded&dirflg=d')
      : Uri.parse('google.navigation:q=$encoded');
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
