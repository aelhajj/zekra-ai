import 'package:flutter/material.dart';

import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../shared/theme.dart';

/// Last microsecond of [day] in local time. Used to clamp "due today" filters
/// without the boilerplate of a six-field [DateTime.copyWith].
DateTime endOfDay(DateTime day) =>
    DateTime(day.year, day.month, day.day, 23, 59, 59, 999, 999);

class TodayTab extends StatefulWidget {
  const TodayTab({super.key});

  @override
  State<TodayTab> createState() => _TodayTabState();
}

class _TodayTabState extends State<TodayTab> {
  late final ZekraStore _store;
  List<ReminderEntity> _reminders = [];
  List<MedScheduleEntity> _meds = [];
  List<EventEntity> _events = [];

  @override
  void initState() {
    super.initState();
    _store = ZekraStore(objectboxStore);
    _refresh();
  }

  void _refresh() {
    setState(() {
      _reminders = _todayReminders();
      _meds = _store.listActiveSchedules();
      _events = _todayEvents();
    });
  }

  /// Pending reminders the patient should act on now: freeform todos (no
  /// trigger time) plus anything triggering on or before end-of-today. Future
  /// med doses stay in the DB but aren't surfaced until their day rolls
  /// around — without this filter, a 14-day MedSchedule top-up floods the
  /// home screen with 28 cards.
  List<ReminderEntity> _todayReminders() {
    final cutoff = endOfDay(DateTime.now());
    final pending = _store.listReminders(pendingOnly: true);
    return pending.where((r) {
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

  List<EventEntity> _todayEvents() {
    final todayPrefix = DateTime.now().toIso8601String().substring(0, 10);
    return _store.listEvents().where((e) => e.eventDate.startsWith(todayPrefix)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isEmpty = _reminders.isEmpty && _meds.isEmpty && _events.isEmpty;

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
            if (_meds.isNotEmpty) ...[
              _SectionHeader(icon: Icons.medication, title: 'Medications'),
              gapSmall,
              for (final med in _meds) _MedCard(med: med, store: _store, onChanged: _refresh),
              gapMedium,
            ],

            // Reminders
            if (_reminders.isNotEmpty) ...[
              _SectionHeader(icon: Icons.notifications_active, title: 'Reminders'),
              gapSmall,
              for (final reminder in _reminders)
                _ReminderCard(reminder: reminder, store: _store, onChanged: _refresh),
              gapMedium,
            ],

            // Events
            if (_events.isNotEmpty) ...[
              _SectionHeader(icon: Icons.event, title: 'Events Today'),
              gapSmall,
              for (final event in _events) _EventCard(event: event),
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
