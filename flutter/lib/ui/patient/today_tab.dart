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
import '../../vision/relations.dart';
import '../shared/theme.dart';

/// Last microsecond of [day] in local time. Used to clamp "due today" filters
/// without the boilerplate of a six-field [DateTime.copyWith].
DateTime endOfDay(DateTime day) =>
    DateTime(day.year, day.month, day.day, 23, 59, 59, 999, 999);

/// State of one scheduled dose right now, from the patient's perspective.
/// Deliberately omits a "did you take it?" interrogation state: AD patients
/// can't reliably answer that, and a false "yes" risks a real overdose.
/// Doses that age past `late` disappear from the patient view and surface
/// on the caregiver's "Unverified doses" list instead.
enum MedDoseState { upcoming, due, late, taken }

class MedDose {
  final MedDoseState state;
  final DateTime scheduledFor;
  final DateTime? takenAt;
  const MedDose({required this.state, required this.scheduledFor, this.takenAt});
}

int _doseStatePriority(MedDoseState s) {
  switch (s) {
    case MedDoseState.due: return 4;
    case MedDoseState.late: return 3;
    case MedDoseState.upcoming: return 2;
    case MedDoseState.taken: return 1;
  }
}

/// Single dose to surface for [med] right now, or null when nothing is
/// timely. A log "claims" a dose when it falls in [dose-30min, dose+4h];
/// thresholds match the home-screen contract above _MedCard.
MedDose? currentMedDose(MedScheduleEntity med, List<MedLogEntity> todayLogs, [DateTime? clock]) {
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
  if (doses.isEmpty) return null;
  doses.sort();

  final logTimes = todayLogs
      .map((l) => DateTime.tryParse(l.takenAt))
      .whereType<DateTime>()
      .toList()
    ..sort();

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

  MedDose? best;
  int bestPriority = -1;
  for (var i = 0; i < doses.length; i++) {
    final dose = doses[i];
    MedDose? candidate;
    if (takenAt.containsKey(i)) {
      if (now.difference(takenAt[i]!) <= const Duration(hours: 2)) {
        candidate = MedDose(
          state: MedDoseState.taken,
          scheduledFor: dose,
          takenAt: takenAt[i],
        );
      }
    } else {
      final delta = now.difference(dose);
      if (delta.isNegative) {
        if (delta.abs() <= const Duration(hours: 2)) {
          candidate = MedDose(state: MedDoseState.upcoming, scheduledFor: dose);
        }
      } else if (delta <= const Duration(minutes: 30)) {
        candidate = MedDose(state: MedDoseState.due, scheduledFor: dose);
      } else if (delta <= const Duration(hours: 6)) {
        candidate = MedDose(state: MedDoseState.late, scheduledFor: dose);
      }
    }
    if (candidate == null) continue;
    final p = _doseStatePriority(candidate.state);
    if (p > bestPriority) {
      bestPriority = p;
      best = candidate;
    }
  }
  return best;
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

  @override
  void initState() {
    super.initState();
    _store = ZekraStore(objectboxStore);
    _profileRepo = PatientProfileRepository(_store);
    _locationService = LocationService(_store);
    _locationFuture = _locationService.inferLocation();
  }

  void _refresh() {
    setState(() {
      _locationFuture = _locationService.inferLocation();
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

    final reminders = _filterTodayReminders(pendingReminders);
    final events = _filterTodayEvents(allEvents);
    final dueMeds = <(MedScheduleEntity, MedDose)>[];
    for (final med in activeMeds) {
      final dose = currentMedDose(med, _store.logsForSchedule(med.uid, todayOnly: true));
      if (dose != null) dueMeds.add((med, dose));
    }
    final isEmpty = reminders.isEmpty && dueMeds.isEmpty && events.isEmpty;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: () async => _refresh(),
        child: ListView(
          padding: edgeInsets,
          children: [
            gapMedium,
            Text('Your Day', style: theme.textTheme.headlineLarge),
            gapSmall,
            Text(
              _formattedDate(),
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
            ),
            gapMedium,

            _LocationCard(
              locationFuture: _locationFuture,
              homeAddress: _profileRepo.get()?.homeAddress ?? '',
            ),
            gapLarge,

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
            if (dueMeds.isNotEmpty) ...[
              _SectionHeader(icon: Icons.medication, title: 'Medications'),
              gapSmall,
              for (final pair in dueMeds)
                _MedCard(
                  med: pair.$1,
                  dose: pair.$2,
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

  String _formattedDate() {
    final now = DateTime.now();
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return '${weekdays[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';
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

/// Patient-facing dose card. Visual state and CTA are driven by [dose.state]
/// — see [MedDoseState] for the contract. Tap "Taken" / "Yes" creates a
/// MedLogEntity stamped at the scheduled dose time so adherence stats line
/// up with the dose the patient meant to confirm, not the moment they
/// happened to look at the phone.
class _MedCard extends StatelessWidget {
  final MedScheduleEntity med;
  final MedDose dose;
  final ZekraStore store;
  final VoidCallback onChanged;
  const _MedCard({
    required this.med,
    required this.dose,
    required this.store,
    required this.onChanged,
  });

  void _confirmTaken(BuildContext context) {
    HapticFeedback.lightImpact();
    final log = MedLogEntity(
      uid: 'ml_${DateTime.now().millisecondsSinceEpoch}',
      takenAt: dose.scheduledFor.toIso8601String(),
      confirmedBy: 'patient',
    );
    log.medSchedule.target = med;
    store.putMedLog(log);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clock = _formatClock(dose.scheduledFor);

    final IconData icon;
    final Color iconColor;
    final Color? cardColor;
    final String message;
    final String? buttonLabel;

    switch (dose.state) {
      case MedDoseState.upcoming:
        icon = Icons.schedule;
        iconColor = colors.outline;
        cardColor = null;
        final relative = _formatRelative(dose.scheduledFor.difference(DateTime.now()));
        message = 'Coming up at $clock ($relative)';
        buttonLabel = null;
        break;
      case MedDoseState.due:
        icon = Icons.notifications_active;
        iconColor = colors.primary;
        cardColor = colors.primaryContainer;
        message = 'Time to take it — $clock';
        buttonLabel = 'Taken';
        break;
      case MedDoseState.late:
        icon = Icons.warning_amber_rounded;
        iconColor = colors.tertiary;
        cardColor = colors.tertiaryContainer;
        message = 'Running late — was due at $clock';
        buttonLabel = 'Taken';
        break;
      case MedDoseState.taken:
        icon = Icons.check_circle;
        iconColor = colors.primary;
        cardColor = colors.secondaryContainer;
        final loggedAt = dose.takenAt == null ? clock : _formatClock(dose.takenAt!);
        message = 'Taken at $loggedAt';
        buttonLabel = null;
        break;
    }

    return Card(
      color: cardColor,
      child: Semantics(
        label: '${med.medication} ${med.dosage}, $message',
        child: ListTile(
          leading: Icon(icon, size: 32, color: iconColor),
          title: Text(
            '${med.medication} — ${med.dosage}',
            style: theme.textTheme.titleMedium,
          ),
          subtitle: Text(message, style: theme.textTheme.bodyMedium),
          trailing: buttonLabel == null
              ? null
              : Semantics(
                  label: '$buttonLabel ${med.medication}',
                  child: FilledButton(
                    onPressed: () => _confirmTaken(context),
                    child: Text(buttonLabel),
                  ),
                ),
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
              onPressed: () {
                store.markReminderDone(reminder.uid);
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

  /// "3:00 PM" if the eventDate carries a time, empty otherwise. We accept
  /// either a date-only ("2026-05-08") or full ISO ("2026-05-08T15:00:00")
  /// since EventEntity stores it as a string.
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
                Icon(Icons.calendar_today,
                    size: 32, color: colors.tertiary),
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
            ],
          ),
        ),
      ),
    );
  }
}

class _LocationCard extends StatelessWidget {
  final Future<String> locationFuture;
  final String homeAddress;

  const _LocationCard({
    required this.locationFuture,
    required this.homeAddress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      color: colors.primaryContainer,
      child: InkWell(
        onTap: () => _openDirectionsHome(homeAddress),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.place, size: 32, color: colors.onPrimaryContainer),
              const SizedBox(width: 16),
              Expanded(
                child: FutureBuilder<String>(
                  future: locationFuture,
                  builder: (context, snapshot) {
                    final label = _labelFor(snapshot);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'You are at',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onPrimaryContainer.withValues(alpha: 0.8),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              Icon(Icons.directions, size: 28, color: colors.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }

  static String _labelFor(AsyncSnapshot<String> snapshot) {
    if (snapshot.connectionState != ConnectionState.done) return 'Locating…';
    final value = snapshot.data ?? 'unknown';
    if (value.isEmpty || value == 'unknown') return 'a place I don\'t know yet';
    return value;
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
