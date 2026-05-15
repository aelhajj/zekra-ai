import 'package:flutter/material.dart';

import '../../../data/zekra_store.dart';
import '../../../models/entities.dart';
import 'med_log_panel.dart';

class MedTile extends StatelessWidget {
  final MedScheduleEntity schedule;
  final ZekraStore store;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const MedTile({
    super.key,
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
          MedLogPanel(schedule: schedule, store: store),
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
