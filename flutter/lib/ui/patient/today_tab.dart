import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/patient_profile_repository.dart';
import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../../services/location_service.dart';
import '../shared/theme.dart';

/// Last microsecond of [day] in local time. Used to clamp "due today" filters
/// without the boilerplate of a six-field [DateTime.copyWith].
DateTime endOfDay(DateTime day) =>
    DateTime(day.year, day.month, day.day, 23, 59, 59, 999, 999);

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
    return events.where((e) => e.eventDate.startsWith(todayPrefix)).toList();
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
    final isEmpty = reminders.isEmpty && activeMeds.isEmpty && events.isEmpty;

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
                style: theme.textTheme.bodyLarge?.copyWith(color: colors.outlineVariant),
                textAlign: TextAlign.center,
              ),
            ],

            // Medications
            if (activeMeds.isNotEmpty) ...[
              _SectionHeader(icon: Icons.medication, title: 'Medications'),
              gapSmall,
              for (final med in activeMeds)
                _MedCard(med: med, store: _store, onChanged: _refresh),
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
              _SectionHeader(icon: Icons.event, title: 'Events Today'),
              gapSmall,
              for (final event in events) _EventCard(event: event),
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

class _MedCard extends StatelessWidget {
  final MedScheduleEntity med;
  final ZekraStore store;
  final VoidCallback onChanged;
  const _MedCard({required this.med, required this.store, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // Check if already taken today
    final todayLogs = store.logsForSchedule(med.uid, todayOnly: true);
    final takenToday = todayLogs.isNotEmpty;

    return Card(
      color: takenToday ? colors.secondaryContainer : null,
      child: Semantics(
        label: '${med.medication} ${med.dosage}, ${takenToday ? "taken" : "not yet taken"}',
        child: ListTile(
          leading: Icon(
            takenToday ? Icons.check_circle : Icons.circle_outlined,
            size: 32,
            color: takenToday ? colors.primary : colors.outline,
          ),
          title: Text(med.medication, style: theme.textTheme.titleMedium),
          subtitle: Text(
            '${med.dosage} — ${med.times.join(", ")}',
            style: theme.textTheme.bodyMedium,
          ),
          trailing: takenToday
              ? null
              : Semantics(
                  label: 'Mark ${med.medication} as taken',
                  child: FilledButton(
                    onPressed: () {
                      store.putMedLog(MedLogEntity(
                        uid: 'ml_${DateTime.now().millisecondsSinceEpoch}',
                        confirmedBy: 'patient',
                      )..medSchedule.targetId = med.obxId);
                      onChanged();
                    },
                    child: const Text('Taken'),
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
  const _EventCard({required this.event});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      child: Semantics(
        label: 'Event: ${event.title}',
        child: ListTile(
          leading: Icon(Icons.calendar_today, size: 28, color: colors.tertiary),
          title: Text(event.title, style: theme.textTheme.titleMedium),
          subtitle: Text(
            event.description ?? event.eventType,
            style: theme.textTheme.bodyMedium,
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
