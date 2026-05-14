import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/med_schedule_materializer.dart';
import '../../services/notification_service.dart';

/// One scheduled dose today that hasn't been confirmed yet — built from
/// `ZekraStore.unverifiedDosesToday` and surfaced as the top banner on the
/// caregiver Meds screen. Caregiver acts on each dose with "Mark taken" or
/// "Skipped"; the patient is never asked because AD recall is unreliable.
class _UnverifiedDose {
  final MedScheduleEntity schedule;
  final DateTime scheduledFor;
  const _UnverifiedDose({required this.schedule, required this.scheduledFor});
}

/// Caregiver-only screen. Lists every [MedScheduleEntity] (active first,
/// paused below) and lets the caregiver add, edit, deactivate, or delete
/// schedules. Saving routes through [MedScheduleMaterializer] which spawns
/// 14 days of `ReminderEntity(category: 'medication')` rows + their local
/// notifications. Editing rebuilds them; the materializer's
/// `cancelAndDeleteFor` is what makes the rebuild idempotent.
class MedsScreen extends ConsumerStatefulWidget {
  const MedsScreen({super.key});

  @override
  ConsumerState<MedsScreen> createState() => _MedsScreenState();
}

class _MedsScreenState extends ConsumerState<MedsScreen> {
  late final ZekraStore _store;
  late final MedScheduleMaterializer _materializer;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    _materializer = ref.read(medScheduleMaterializerProvider);
  }

  Future<void> _addMed() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const _MedFormPage()),
    );
  }

  Future<void> _editMed(MedScheduleEntity schedule) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _MedFormPage(existing: schedule)),
    );
  }

  Future<void> _deleteMed(MedScheduleEntity schedule) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete medication?'),
        content: Text(
          '${schedule.medication} and all its scheduled doses will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _materializer.cancelAndDeleteFor(schedule.uid);
    _store.deleteMedSchedule(schedule.uid);
  }

  Future<void> _resolveDose(_UnverifiedDose dose, {required bool taken}) async {
    await _store.putMedLog(
      MedLogEntity(
        uid: 'ml_${DateTime.now().millisecondsSinceEpoch}',
        takenAt: dose.scheduledFor.toIso8601String(),
        confirmedBy: taken ? 'caregiver' : 'caregiver_skipped',
        skipped: !taken,
      ),
      schedule: dose.schedule,
      scheduler: NotificationService.instance,
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allMedSchedulesProvider).value ?? const [];
    // Force rebuild when any dose is logged — `unverifiedDosesToday` and the
    // adherence rows below all do one-shot `logsForSchedule` reads that
    // don't track medLogBox themselves.
    ref.watch(allMedLogsProvider);
    final active = all.where((s) => s.active).toList();
    final paused = all.where((s) => !s.active).toList();

    final unverified = <_UnverifiedDose>[];
    for (final schedule in active) {
      for (final dose in _store.unverifiedDosesToday(schedule)) {
        unverified.add(_UnverifiedDose(schedule: schedule, scheduledFor: dose));
      }
    }
    unverified.sort((a, b) => a.scheduledFor.compareTo(b.scheduledFor));

    return Scaffold(
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: FilledButton.icon(
                onPressed: _addMed,
                icon: const Icon(Icons.medication_outlined),
                label: const Text('Add medication'),
              ),
            ),
            if (active.isEmpty && paused.isEmpty)
              const Expanded(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No medications yet.\n'
                      'Tap "Add medication" to schedule doses; the patient\'s '
                      'phone will fire a notification at each dose time.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    if (unverified.isNotEmpty)
                      _UnverifiedPanel(
                        doses: unverified,
                        onTaken: (d) => _resolveDose(d, taken: true),
                        onSkipped: (d) => _resolveDose(d, taken: false),
                      ),
                    if (active.isNotEmpty) ...[
                      _SectionHeader(label: 'Active', count: active.length),
                      for (final schedule in active)
                        _MedTile(
                          schedule: schedule,
                          store: _store,
                          onEdit: () => _editMed(schedule),
                          onDelete: () => _deleteMed(schedule),
                        ),
                    ],
                    if (paused.isNotEmpty) ...[
                      _SectionHeader(label: 'Paused', count: paused.length),
                      for (final schedule in paused)
                        _MedTile(
                          schedule: schedule,
                          store: _store,
                          onEdit: () => _editMed(schedule),
                          onDelete: () => _deleteMed(schedule),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _UnverifiedPanel extends StatelessWidget {
  final List<_UnverifiedDose> doses;
  final void Function(_UnverifiedDose) onTaken;
  final void Function(_UnverifiedDose) onSkipped;

  const _UnverifiedPanel({
    required this.doses,
    required this.onTaken,
    required this.onSkipped,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.health_and_safety, color: colors.onErrorContainer),
                const SizedBox(width: 8),
                Text(
                  'Unverified doses today · ${doses.length}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Patient hasn\'t confirmed these. Check the pill organizer or '
              'ask in person, then mark each one taken or skipped.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 12),
            for (final dose in doses)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${dose.schedule.medication} ${dose.schedule.dosage} · '
                        '${_formatClock(dose.scheduledFor)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => onSkipped(dose),
                      child: const Text('Skipped'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => onTaken(dose),
                      child: const Text('Taken'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _formatClock(DateTime t) {
  final hour12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
  final minute = t.minute.toString().padLeft(2, '0');
  final ampm = t.hour < 12 ? 'AM' : 'PM';
  return '$hour12:$minute $ampm';
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final int count;

  const _SectionHeader({required this.label, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Text(
        '$label · $count',
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _MedTile extends StatelessWidget {
  final MedScheduleEntity schedule;
  final ZekraStore store;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _MedTile({
    required this.schedule,
    required this.store,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final times = schedule.times;
    final todayTaken = store
        .logsForSchedule(schedule.uid, todayOnly: true)
        .where((l) => !l.skipped)
        .length;
    final adherenceLabel = '$todayTaken/${times.length} today';

    return Card(
      child: ExpansionTile(
        leading: Icon(
          Icons.medication,
          color: schedule.active
              ? theme.colorScheme.primary
              : theme.colorScheme.outline,
        ),
        title: Text(
          '${schedule.medication} ${schedule.dosage}',
          style: theme.textTheme.titleMedium,
        ),
        subtitle: Text('${times.join(", ")} · $adherenceLabel'),
        children: [
          _MedLogPanel(schedule: schedule, store: store),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit'),
              ),
              TextButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete'),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ],
      ),
    );
  }
}

class _MedLogPanel extends StatelessWidget {
  final MedScheduleEntity schedule;
  final ZekraStore store;

  const _MedLogPanel({required this.schedule, required this.store});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final since = now.subtract(const Duration(days: 7));
    final logs = store
        .logsForSchedule(schedule.uid)
        .where((log) {
          final taken = DateTime.tryParse(log.takenAt);
          return taken != null && taken.isAfter(since);
        })
        .toList()
      ..sort((a, b) => b.takenAt.compareTo(a.takenAt));

    final expected = schedule.times.length * 7;
    final logged = logs.where((l) => !l.skipped).length;
    final skipped = logs.where((l) => l.skipped).length;
    final missed = (expected - logged - skipped).clamp(0, expected);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _stat(theme, 'Logged', '$logged', theme.colorScheme.primary),
              if (skipped > 0)
                _stat(theme, 'Skipped', '$skipped', theme.colorScheme.tertiary),
              _stat(theme, 'Missed', '$missed', theme.colorScheme.error),
              _stat(theme, 'Expected', '$expected', theme.colorScheme.outline),
            ],
          ),
          const SizedBox(height: 8),
          if (logs.isEmpty)
            Text(
              'No doses logged in the last 7 days.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final log in logs)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      log.skipped ? Icons.cancel : Icons.check_circle,
                      size: 18,
                      color: log.skipped ? theme.colorScheme.tertiary : null,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_formatLogTime(log.takenAt)} · '
                        '${log.skipped ? "skipped" : log.confirmedBy}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _stat(ThemeData theme, String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label $value',
        style: theme.textTheme.bodyMedium?.copyWith(color: color),
      ),
    );
  }
}

String _formatLogTime(String iso) {
  final dt = DateTime.tryParse(iso)?.toLocal();
  if (dt == null) return iso;
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '${months[dt.month - 1]} ${dt.day} $hh:$mm';
}

// ─── Form page (create + edit) ──────────────────────────────────────────────

class _MedFormPage extends ConsumerStatefulWidget {
  final MedScheduleEntity? existing;

  const _MedFormPage({this.existing});

  @override
  ConsumerState<_MedFormPage> createState() => _MedFormPageState();
}

class _MedFormPageState extends ConsumerState<_MedFormPage> {
  late final ZekraStore _store;
  late final MedScheduleMaterializer _materializer;
  final _uuid = const Uuid();
  final _formKey = GlobalKey<FormState>();
  final _medicationController = TextEditingController();
  final _dosageController = TextEditingController();
  final _notesController = TextEditingController();

  final List<TimeOfDay> _times = [];
  bool _active = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    _materializer = ref.read(medScheduleMaterializerProvider);
    final existing = widget.existing;
    if (existing != null) {
      _medicationController.text = existing.medication;
      _dosageController.text = existing.dosage;
      _notesController.text = existing.notes ?? '';
      _active = existing.active;
      _times.addAll(existing.times.map(_parseTime).whereType<TimeOfDay>());
    }
  }

  @override
  void dispose() {
    _medicationController.dispose();
    _dosageController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _addTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 8, minute: 0),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _times.add(picked);
      _times.sort((a, b) => (a.hour * 60 + a.minute) - (b.hour * 60 + b.minute));
    });
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_times.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one dose time.')),
      );
      return;
    }

    final existing = widget.existing;
    final uid = existing?.uid ?? 'med_${_uuid.v4()}';
    final timesJson = jsonEncode(_times.map(_formatTimeOfDay).toList());
    final medication = _medicationController.text.trim();
    final dosage = _dosageController.text.trim();

    // Block accidental duplicates: the per-instance _isSaving guard only
    // catches double-taps within one form; navigating to "Add medication"
    // twice still creates two schedules. Confirm before doing so.
    final duplicate = _store
        .listAllSchedules()
        .where((s) =>
            s.uid != uid &&
            s.medication.toLowerCase() == medication.toLowerCase() &&
            s.dosage.toLowerCase() == dosage.toLowerCase() &&
            s.timesJson == timesJson)
        .firstOrNull;
    if (duplicate != null) {
      final keep = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Already scheduled'),
          content: Text(
            '$medication $dosage at the same times is already on the list. '
            'Add another anyway?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Add anyway'),
            ),
          ],
        ),
      );
      if (keep != true) return;
    }

    setState(() => _isSaving = true);

    final schedule = MedScheduleEntity(
      uid: uid,
      medication: medication,
      dosage: dosage,
      timesJson: timesJson,
      notes: _notesController.text.trim().isEmpty
          ? null
          : _notesController.text.trim(),
      active: _active,
    );

    try {
      // Cancel-then-rematerialize is the same idempotent dance the resume hook
      // relies on; reusing it here means dose times can change without leaving
      // orphan notifications behind.
      await _materializer.cancelAndDeleteFor(uid);
      _store.putMedSchedule(schedule);
      if (_active) await _materializer.materialize(schedule);
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn\'t save: $e')),
        );
      }
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isEdit = widget.existing != null;

    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? 'Edit medication' : 'New medication')),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextFormField(
                controller: _medicationController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Medication',
                  hintText: 'Donepezil, Metformin',
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Medication name is required'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _dosageController,
                decoration: const InputDecoration(
                  labelText: 'Dosage',
                  hintText: '1 tablet, 5 mg',
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Dosage is required'
                    : null,
              ),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Dose times', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      if (_times.isEmpty)
                        Text(
                          'No times yet — add at least one.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < _times.length; i++)
                              InputChip(
                                label: Text(_formatTimeOfDay(_times[i])),
                                onDeleted: () =>
                                    setState(() => _times.removeAt(i)),
                              ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _addTime,
                        icon: const Icon(Icons.add),
                        label: const Text('Add time'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _notesController,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'Take with food',
                ),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                value: _active,
                onChanged: (v) => setState(() => _active = v),
                title: const Text('Active'),
                subtitle: Text(
                  _active
                      ? 'Doses will be scheduled and notify the patient.'
                      : 'Paused — no notifications, but kept on file.',
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _isSaving ? null : _save,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save),
                label: Text(
                  _isSaving
                      ? 'Saving…'
                      : (isEdit ? 'Save changes' : 'Create medication'),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              const SizedBox(height: 24),
              Text(
                'Saving spawns 14 days of dose reminders linked to this '
                'medication. Editing the times rebuilds them — old '
                'notifications are cancelled before new ones are scheduled.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

TimeOfDay? _parseTime(String value) {
  final parts = value.split(':');
  if (parts.length != 2) return null;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  return TimeOfDay(hour: hour, minute: minute);
}

String _formatTimeOfDay(TimeOfDay tod) {
  final hh = tod.hour.toString().padLeft(2, '0');
  final mm = tod.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
