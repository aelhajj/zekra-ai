import 'package:flutter/material.dart';

import '../../../models/entities.dart';

/// One scheduled dose today that hasn't been confirmed yet — built from
/// `ZekraStore.unverifiedDosesToday` and surfaced as the top banner on the
/// caregiver Meds screen. Caregiver acts on each dose with "Mark taken" or
/// "Skipped"; the patient is never asked because AD recall is unreliable.
class UnverifiedDose {
  final MedScheduleEntity schedule;
  final DateTime scheduledFor;
  const UnverifiedDose({required this.schedule, required this.scheduledFor});
}

class UnverifiedPanel extends StatelessWidget {
  final List<UnverifiedDose> doses;
  final void Function(UnverifiedDose) onTaken;
  final void Function(UnverifiedDose) onSkipped;

  const UnverifiedPanel({
    super.key,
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
