import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/zekra_store.dart';

/// Caregiver-only screen. Read-only chronological feed of the last 7 days —
/// medication doses logged, reminders the patient marked done, and memories
/// the caregiver authored. Used as oversight, not management.
///
/// v2 (deferred): patient app-usage telemetry and recent face-recognitions
/// from "Who's with me?" — neither is modeled today.
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(zekraStoreProvider);
    final now = DateTime.now();
    final since = now.subtract(const Duration(days: 7));
    final entries = _collectEntries(store, since);

    return Scaffold(
      body: SafeArea(
        top: false,
        child: entries.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Nothing logged in the last 7 days.\n'
                    "Doses, completed reminders, and new memories will show up here.",
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) => _ActivityRow(entry: entries[i]),
              ),
      ),
    );
  }

  List<_ActivityEntry> _collectEntries(ZekraStore store, DateTime since) {
    final entries = <_ActivityEntry>[];

    for (final log in store.listMedLogs(since: since)) {
      final taken = DateTime.tryParse(log.takenAt);
      if (taken == null) continue;
      final schedule = log.medSchedule.target;
      final medName = schedule?.medication ?? 'medication';
      entries.add(_ActivityEntry(
        timestamp: taken,
        icon: Icons.medication,
        title: 'Took $medName',
        subtitle: 'Confirmed by ${log.confirmedBy}',
      ));
    }

    for (final reminder in store.listCompletedReminders(since: since)) {
      final updatedAt = DateTime.tryParse(reminder.updatedAt);
      if (updatedAt == null) continue;
      entries.add(_ActivityEntry(
        timestamp: updatedAt,
        icon: Icons.task_alt,
        title: 'Done: ${reminder.title}',
        subtitle: reminder.content.isNotEmpty
            ? reminder.content
            : reminder.category,
      ));
    }

    for (final memory in store.listMemories()) {
      final created = DateTime.tryParse(memory.createdAt);
      if (created == null || created.isBefore(since)) continue;
      final names = memory.people.map((p) => p.name).toList();
      entries.add(_ActivityEntry(
        timestamp: created,
        icon: Icons.favorite,
        title: 'Memory added: ${memory.title}',
        subtitle: names.isEmpty ? 'No people linked' : names.join(', '),
      ));
    }

    entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return entries;
  }
}

class _ActivityEntry {
  final DateTime timestamp;
  final IconData icon;
  final String title;
  final String subtitle;

  _ActivityEntry({
    required this.timestamp,
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

class _ActivityRow extends StatelessWidget {
  final _ActivityEntry entry;

  const _ActivityRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(entry.icon, color: theme.colorScheme.primary),
      title: Text(entry.title, style: theme.textTheme.titleMedium),
      subtitle: Text(entry.subtitle),
      trailing: Text(
        _formatTimestamp(entry.timestamp),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

String _formatTimestamp(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  final diff = now.difference(local);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  if (diff.inDays < 1) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[local.month - 1]} ${local.day}';
}
