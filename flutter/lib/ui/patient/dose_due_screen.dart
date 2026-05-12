import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';

/// Calm, single-button screen reached when the patient taps a med-reminder
/// notification. Tapping Done marks the reminder complete and writes a
/// MedLog row, then pops back to the patient shell.
class DoseDueScreen extends ConsumerWidget {
  final String reminderUid;

  const DoseDueScreen({super.key, required this.reminderUid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(zekraStoreProvider);
    final reminder = store.getReminderByUid(reminderUid);

    final theme = Theme.of(context);

    if (reminder == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Reminder not found',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final medication = reminder.title;
    final detail = reminder.content;
    final semanticSummary = detail.isEmpty
        ? 'Time to take $medication'
        : 'Time to take $medication, $detail';

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Semantics(
                label: semanticSummary,
                container: true,
                child: Column(
                  children: [
                    Icon(
                      Icons.medical_services_outlined,
                      size: 96,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Time to take',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      medication,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.displaySmall,
                    ),
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        detail,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                    ],
                  ],
                ),
              ),
              const Spacer(),
              Semantics(
                button: true,
                label: 'Mark $medication as taken',
                child: SizedBox(
                  height: 72,
                  child: FilledButton(
                    onPressed: () async {
                      await _markDone(context, store, reminder);
                    },
                    child: const Text('Done', style: TextStyle(fontSize: 28)),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _markDone(
    BuildContext context,
    ZekraStore store,
    ReminderEntity reminder,
  ) async {
    HapticFeedback.lightImpact();
    final scheduler = NotificationService.instance;
    await store.markReminderDone(reminder.uid, scheduler: scheduler);
    final schedule = reminder.medSchedule.target;
    if (schedule != null) {
      // Stamp takenAt with the dose's scheduled time, not "now". A patient
      // who taps the notification 30min late should still attribute to the
      // intended dose so adherence stats and the today-view dose-claim
      // window match the home-page confirm path (today_tab._confirmTaken).
      final scheduled = DateTime.tryParse(reminder.triggerAt ?? '');
      await store.putMedLog(
        MedLogEntity(
          uid: const Uuid().v4(),
          takenAt: (scheduled ?? DateTime.now()).toIso8601String(),
          confirmedBy: 'patient',
        ),
        schedule: schedule,
        scheduler: scheduler,
      );
    }
    if (!context.mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }
}
