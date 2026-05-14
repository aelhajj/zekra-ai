import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../data/zekra_providers.dart';
import '../shared/theme.dart';

/// Caregiver-mode landing screen — at-a-glance counts and the patient's
/// current day. Designed for a "is everything OK?" check, not for editing.
/// Tapping a card hands off to the matching tab via [onJump].
class CaregiverHomeScreen extends ConsumerWidget {
  final void Function(int tabIndex) onJump;

  const CaregiverHomeScreen({super.key, required this.onJump});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final profile = ref.watch(patientProfileProvider);
    final reminders = ref.watch(pendingRemindersProvider).value ?? const [];
    final meds = ref.watch(activeMedSchedulesProvider).value ?? const [];
    final events = ref.watch(allEventsProvider).value ?? const [];
    final memories = ref.watch(allMemoriesProvider).value ?? const [];

    final todayPrefix = DateTime.now().toIso8601String().substring(0, 10);
    final eventsToday =
        events.where((e) => e.eventDate.startsWith(todayPrefix)).length;
    // Dedupe per-dose medication reminders so the stat card matches what the
    // caregiver sees in the Care plan → Reminders list.
    final remindersPending = dedupePendingMedicationReminders(
      reminders.where((r) => !r.done).toList(),
    ).length;

    final name = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : profile?.name ?? 'the patient';

    return SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text("Caring for $name", style: theme.textTheme.headlineMedium),
          gapSmall,
          Text(
            'Tap a card to manage that area.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
          gapLarge,
          _StatCard(
            icon: Icons.medication_outlined,
            iconColor: colors.primary,
            title: 'Medications',
            value: '${meds.length} active',
            onTap: () => onJump(1),
          ),
          _StatCard(
            icon: Icons.alarm_outlined,
            iconColor: colors.tertiary,
            title: 'Pending reminders',
            value: '$remindersPending',
            onTap: () => onJump(1),
          ),
          _StatCard(
            icon: Icons.event_outlined,
            iconColor: colors.secondary,
            title: 'Events today',
            value: '$eventsToday',
            onTap: () => onJump(1),
          ),
          _StatCard(
            icon: Icons.favorite_outline,
            iconColor: colors.primary,
            title: 'Memories captured',
            value: '${memories.length}',
            onTap: () => onJump(2),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String value;
  final VoidCallback onTap;

  const _StatCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              Icon(icon, size: 28, color: iconColor),
              const SizedBox(width: 16),
              Expanded(
                child: Text(title, style: theme.textTheme.titleMedium),
              ),
              Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, color: colors.outline),
            ],
          ),
        ),
      ),
    );
  }
}
