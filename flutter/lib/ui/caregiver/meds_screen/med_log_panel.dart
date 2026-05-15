import 'package:flutter/material.dart';

import '../../../data/zekra_store.dart';
import '../../../models/entities.dart';

class MedLogPanel extends StatelessWidget {
  final MedScheduleEntity schedule;
  final ZekraStore store;

  const MedLogPanel({super.key, required this.schedule, required this.store});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final since = now.subtract(const Duration(days: 7));
    final logs = store.logsForSchedule(schedule.uid).where((log) {
      final taken = DateTime.tryParse(log.takenAt);
      return taken != null && taken.isAfter(since);
    }).toList()..sort((a, b) => b.takenAt.compareTo(a.takenAt));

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
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '${months[dt.month - 1]} ${dt.day} $hh:$mm';
}
