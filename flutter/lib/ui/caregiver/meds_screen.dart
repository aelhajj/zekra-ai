import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/med_schedule_materializer.dart';
import '../../services/notification_service.dart';
import 'meds_screen/med_form_page.dart';
import 'meds_screen/med_tile.dart';
import 'meds_screen/section_header.dart';
import 'meds_screen/unverified_panel.dart';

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
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const MedFormPage()));
  }

  Future<void> _editMed(MedScheduleEntity schedule) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => MedFormPage(existing: schedule)),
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

  Future<void> _resolveDose(UnverifiedDose dose, {required bool taken}) async {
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
    final active = all.where((s) => s.active).toList();
    final paused = all.where((s) => !s.active).toList();

    final unverified = <UnverifiedDose>[];
    for (final schedule in active) {
      for (final dose in _store.unverifiedDosesToday(schedule)) {
        unverified.add(UnverifiedDose(schedule: schedule, scheduledFor: dose));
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
                      UnverifiedPanel(
                        doses: unverified,
                        onTaken: (d) => _resolveDose(d, taken: true),
                        onSkipped: (d) => _resolveDose(d, taken: false),
                      ),
                    if (active.isNotEmpty) ...[
                      SectionHeader(label: 'Active', count: active.length),
                      for (final schedule in active)
                        MedTile(
                          schedule: schedule,
                          store: _store,
                          onEdit: () => _editMed(schedule),
                          onDelete: () => _deleteMed(schedule),
                        ),
                    ],
                    if (paused.isNotEmpty) ...[
                      SectionHeader(label: 'Paused', count: paused.length),
                      for (final schedule in paused)
                        MedTile(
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
