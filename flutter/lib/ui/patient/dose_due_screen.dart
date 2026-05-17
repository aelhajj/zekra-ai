import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';

/// Single-button med-reminder confirmation screen. Tapping Done marks
/// the reminder complete and writes a MedLog row.
class DoseDueScreen extends ConsumerStatefulWidget {
  final String reminderUid;

  const DoseDueScreen({super.key, required this.reminderUid});

  @override
  ConsumerState<DoseDueScreen> createState() => _DoseDueScreenState();
}

class _DoseDueScreenState extends ConsumerState<DoseDueScreen> {
  bool _submitting = false;

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(zekraStoreProvider);
    final reminder = store.getReminderByUid(widget.reminderUid);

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
                    onPressed: _submitting
                        ? null
                        : () async {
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
    setState(() => _submitting = true);
    HapticFeedback.lightImpact();
    final scheduler = NotificationService.instance;
    await store.markReminderDone(reminder.uid, scheduler: scheduler);
    // Re-fetch — markReminderDone may have mutated the reminder + relations,
    // so `reminder.medSchedule.target` on the original snapshot can be stale.
    final fresh = store.getReminderByUid(reminder.uid);
    final schedule = fresh?.medSchedule.target;
    if (schedule != null) {
      // Stamp takenAt with the dose's scheduled time, not "now", so a late
      // tap still attributes to the intended dose (matches today_tab).
      final scheduled = DateTime.tryParse(fresh?.triggerAt ?? '');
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
