import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../data/zekra_store.dart';
import '../../../models/entities.dart';
import '../../../services/med_schedule_materializer.dart';

class MedFormPage extends ConsumerStatefulWidget {
  final MedScheduleEntity? existing;

  const MedFormPage({super.key, this.existing});

  @override
  ConsumerState<MedFormPage> createState() => _MedFormPageState();
}

class _MedFormPageState extends ConsumerState<MedFormPage> {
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
      _times.sort(
        (a, b) => (a.hour * 60 + a.minute) - (b.hour * 60 + b.minute),
      );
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
        .where(
          (s) =>
              s.uid != uid &&
              s.medication.toLowerCase() == medication.toLowerCase() &&
              s.dosage.toLowerCase() == dosage.toLowerCase() &&
              s.timesJson == timesJson,
        )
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
      if (_active) {
        final result = await _materializer.materialize(schedule);
        if (!result.success && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(result.summary()!)),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Couldn\'t save: $e')));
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
      appBar: AppBar(
        title: Text(isEdit ? 'Edit medication' : 'New medication'),
      ),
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
                onPressed: _isSaving
                    ? null
                    : () => Navigator.of(context).pop(false),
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
