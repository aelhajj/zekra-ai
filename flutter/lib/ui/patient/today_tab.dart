import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/patient_profile_repository.dart';
import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../../services/location_service.dart';
import '../../services/notification_service.dart';
import '../../vision/relations.dart';
import '../shared/theme.dart';

/// Last microsecond of [day] in local time. Used to clamp "due today" filters
/// without the boilerplate of a six-field [DateTime.copyWith].
DateTime endOfDay(DateTime day) =>
    DateTime(day.year, day.month, day.day, 23, 59, 59, 999, 999);

/// State of one scheduled dose right now, from the patient's perspective.
/// Deliberately omits a "did you take it?" interrogation state: AD patients
/// can't reliably answer that, and a false "yes" risks a real overdose.
enum MedDoseState { upcoming, due, late, missed, taken }

class MedDose {
  final MedDoseState state;
  final DateTime scheduledFor;
  final DateTime? takenAt;
  const MedDose({required this.state, required this.scheduledFor, this.takenAt});
}

/// Every dose slot for [med] today, in time order. Each slot carries a
/// state — taken / upcoming / due / late / missed. The patient view shows
/// the full list so the morning's "✓ taken" stays visible alongside the
/// evening's "due now"; without that, an AD patient who confirmed at 8 AM
/// has no visual proof at 5 PM and may double-dose.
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
  final hour12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
  final minute = t.minute.toString().padLeft(2, '0');
  final ampm = t.hour < 12 ? 'AM' : 'PM';
  return '$hour12:$minute $ampm';
}

String _formatRelative(Duration d) {
  final m = d.inMinutes;
  if (m < 1) return 'now';
  if (m < 60) return 'in $m min';
  final h = d.inHours;
  final remM = m - h * 60;
  if (remM == 0) return h == 1 ? 'in 1 hour' : 'in $h hours';
  return 'in ${h}h ${remM}m';
}

class TodayTab extends ConsumerStatefulWidget {
  const TodayTab({super.key});

  @override
  ConsumerState<TodayTab> createState() => _TodayTabState();
}

class _TodayTabState extends ConsumerState<TodayTab> {
  late final ZekraStore _store;
  late final PatientProfileRepository _profileRepo;
  late final LocationService _locationService;
  late Future<String> _locationFuture;
  // Distance from home in km, refreshed alongside `_locationFuture`.
  // Drives the soft fallback label on `_LocationCard` when the GPS hit
  // isn't a named POI — "Somewhere close to home" vs "A bit far from
  // home" rather than a raw street address.
  late Future<double?> _distanceFromHomeFuture;

  @override
  void initState() {
    super.initState();
    _store = zekraStore;
    _profileRepo = PatientProfileRepository(_store);
    _locationService = LocationService(_store);
    _locationFuture = _locationService.inferLocation();
    _distanceFromHomeFuture = _locationService.distanceFromHomeKm();
  }

  void _refresh() {
    setState(() {
      _locationFuture = _locationService.inferLocation();
      _distanceFromHomeFuture = _locationService.distanceFromHomeKm();
    });
  }

  /// Reminders the patient should see on the home screen: freeform todos (no
  /// trigger time) plus anything triggering on or before end-of-today, with
  /// medication-category entries excluded. Med doses already appear in the
  /// dedicated Medications section; surfacing them again as imperative
  /// reminder cards reads as "take this now" even when the dose time is
  /// hours away. The notification still fires at the trigger time.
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

  /// "Who's with you today" when at least one event has a linked person —
  /// keeps "Events Today" otherwise. Surfacing people first matches the
  /// orientation-home framing in the Phase 6 brief.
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
    // Watch the log box so a new MedLog (e.g. from agent `log_dose_taken`)
    // forces this tab to rebuild — the per-schedule `_store.logsForSchedule`
    // below is a one-shot read, so without this watch the dose card stays
    // on "Upcoming" until the next manual refresh or app restart.
    ref.watch(allMedLogsProvider);

    final reminders = _filterTodayReminders(pendingReminders);
    final events = _filterTodayEvents(allEvents);
    // Dedupe identical schedules — caregiver may have accidentally added the
    // same prescription multiple times. Patient sees one card per unique
    // (medication, dosage, times) tuple, not N copies of the same Vyvanse.
    final dedupedMeds = <String, MedScheduleEntity>{};
    for (final med in activeMeds) {
      final key = '${med.medication.toLowerCase()}|${med.dosage.toLowerCase()}|${med.timesJson}';
      dedupedMeds.putIfAbsent(key, () => med);
    }
    final medsToday = <(MedScheduleEntity, List<MedDose>)>[];
    for (final med in dedupedMeds.values) {
      final logs = _store.logsForSchedule(med.uid, todayOnly: true);
      final doses = dosesForToday(med, logs);
      debugPrint(
        'today_tab: ${med.medication} ${med.dosage} (uid=${med.uid}) → '
        '${logs.length} log(s) today, '
        'states=${doses.map((d) => "${d.scheduledFor.hour}:${d.scheduledFor.minute.toString().padLeft(2, "0")}=${d.state.name}").join(",")}',
      );
      if (doses.isNotEmpty) medsToday.add((med, doses));
    }
    final isEmpty = reminders.isEmpty && medsToday.isEmpty && events.isEmpty;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: () async => _refresh(),
        child: ListView(
          padding: edgeInsets,
          children: [
            // Date is already shown in the patient shell header — no need
            // to repeat it here. "Your Day" stays as the section title.
            Text('Your Day', style: theme.textTheme.headlineMedium),
            gapSmall,
            _LocationCard(
              locationFuture: _locationFuture,
              distanceFuture: _distanceFromHomeFuture,
              homeAddress: _profileRepo.get()?.homeAddress ?? '',
            ),
            gapMedium,

            if (isEmpty) ...[
              const SizedBox(height: 48),
              Icon(Icons.wb_sunny, size: 80, color: colors.outlineVariant),
              gapMedium,
              Text(
                'Nothing scheduled for today',
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],

            // Medications
            if (medsToday.isNotEmpty) ...[
              _SectionHeader(icon: Icons.medication, title: 'Medications'),
              gapSmall,
              for (final pair in medsToday)
                _MedCard(
                  med: pair.$1,
                  doses: pair.$2,
                  store: _store,
                  onChanged: _refresh,
                ),
              gapMedium,
            ],

            // Reminders
            if (reminders.isNotEmpty) ...[
              _SectionHeader(icon: Icons.notifications_active, title: 'Reminders'),
              gapSmall,
              for (final reminder in reminders)
                _ReminderCard(reminder: reminder, store: _store, onChanged: _refresh),
              gapMedium,
            ],

            // Events
            if (events.isNotEmpty) ...[
              _SectionHeader(
                icon: Icons.event,
                title: _eventsHeader(events),
              ),
              gapSmall,
              Builder(builder: (_) {
                final graph = _store.relationGraphSnapshot();
                return Column(
                  children: [
                    for (final event in events)
                      _EventCard(event: event, graph: graph),
                  ],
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

/// Patient-facing dose card. One card per medication; each scheduled dose
/// today is rendered as its own row so a morning "✓ taken" stays visible
/// alongside an evening "due now". Tap "Taken" stamps a MedLogEntity at the
/// scheduled dose time so adherence stats line up with the dose the patient
/// meant to confirm, not the moment they happened to look at the phone.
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
        final relative = _formatRelative(dose.scheduledFor.difference(DateTime.now()));
        message = 'At $clock ($relative)';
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

    return Semantics(
      label: '${med.medication} ${med.dosage}, $message',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(icon, size: 24, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text(message, style: textStyle),
            ),
            if (showButton)
              Semantics(
                label: 'Mark ${med.medication} as taken',
                child: FilledButton(
                  onPressed: onTaken,
                  child: const Text('Taken'),
                ),
              ),
          ],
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
    final parsed = DateTime.tryParse(event.eventDate);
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
        onTap: () => _showDetails(context),
        borderRadius: BorderRadius.circular(16),
        child: Semantics(
          label: semanticParts.join(', '),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (person != null)
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: colors.tertiaryContainer,
                    child: Text(
                      person.name.isNotEmpty ? person.name[0].toUpperCase() : '?',
                      style: theme.textTheme.headlineMedium
                          ?.copyWith(color: colors.onTertiaryContainer),
                    ),
                  )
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
                child: FutureBuilder<String>(
                  future: locationFuture,
                  builder: (context, locationSnapshot) => FutureBuilder<double?>(
                    future: distanceFuture,
                    builder: (context, distanceSnapshot) {
                      final (leadIn, label) =
                          _labelFor(locationSnapshot, distanceSnapshot.data);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            leadIn,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: textColor.withValues(alpha: 0.7),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            label,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: textColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const Icon(Icons.directions, size: 28, color: accentColor),
            ],
          ),
        ),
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
    if (distanceKm != null) {
      if (distanceKm < 0.5) {
        return ('Right now', 'Somewhere near home');
      }
      if (distanceKm < 3) {
        return ('Right now', 'Somewhere close to home');
      }
      if (distanceKm < 15) {
        return ('Right now', 'A short way from home');
      }
      return ('Right now', 'A bit far from home');
    }
    return ('Right now', 'Somewhere new');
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
