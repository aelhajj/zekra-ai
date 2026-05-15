import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../auth/app_mode.dart';
import '../../data/zekra_providers.dart';
import '../../models/entities.dart';
import '../shared/gradient_avatar.dart';

/// Caregiver-mode landing screen — at-a-glance counts. Tapping a card hands
/// off to the matching tab via [onJump].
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
    final remindersPending = dedupePendingMedicationReminders(
      reminders.where((r) => !r.done).toList(),
    ).length;

    return SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          _HeroCard(
            profile: profile,
            remindersPending: remindersPending,
            medsCount: meds.length,
            eventsToday: eventsToday,
          ),
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 12),
            child: Text(
              'Manage',
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
          ),
          _StatCard(
            icon: PhosphorIconsDuotone.pill,
            accent: colors.primary,
            title: 'Medications',
            value: '${meds.length}',
            onTap: () => onJump(1),
          ),
          _StatCard(
            icon: PhosphorIconsDuotone.bellRinging,
            accent: colors.tertiary,
            title: 'Pending reminders',
            value: '$remindersPending',
            onTap: () => onJump(1),
          ),
          _StatCard(
            icon: PhosphorIconsDuotone.calendarDots,
            accent: colors.secondary,
            title: 'Events today',
            value: '$eventsToday',
            onTap: () => onJump(1),
          ),
          _StatCard(
            icon: PhosphorIconsDuotone.heart,
            accent: colors.primary,
            title: 'Memories captured',
            value: '${memories.length}',
            onTap: () => onJump(2),
          ),
        ],
      ),
    );
  }
}

/// Greeting + at-a-glance summary. Sits on a gradient panel so the landing
/// screen reads as a dashboard, not a settings list.
class _HeroCard extends StatelessWidget {
  final PatientProfileEntity? profile;
  final int remindersPending;
  final int medsCount;
  final int eventsToday;

  const _HeroCard({
    required this.profile,
    required this.remindersPending,
    required this.medsCount,
    required this.eventsToday,
  });

  String get _displayName {
    final p = profile;
    if (p == null) return 'the patient';
    if (p.preferredName.isNotEmpty) return p.preferredName;
    if (p.name.isNotEmpty) return p.name;
    return 'the patient';
  }

  String get _fullName => profile?.name ?? '';

  String _summaryLine() {
    final bits = <String>[];
    if (medsCount > 0) bits.add('$medsCount med${medsCount == 1 ? '' : 's'}');
    if (remindersPending > 0) {
      bits.add('$remindersPending reminder${remindersPending == 1 ? '' : 's'}');
    }
    if (eventsToday > 0) {
      bits.add('$eventsToday event${eventsToday == 1 ? '' : 's'} today');
    }
    if (bits.isEmpty) return 'All clear right now.';
    return bits.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(colors.primary, colors.primaryContainer, 0.35)!,
            Color.lerp(colors.primary, colors.tertiaryContainer, 0.55)!,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: 0.18),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GradientAvatar(seed: _fullName.isNotEmpty ? _fullName : _displayName, size: 72),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Caring for',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onPrimary.withValues(alpha: 0.78),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      _displayName,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: colors.onPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_fullName.isNotEmpty && _fullName != _displayName)
                      Text(
                        _fullName,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onPrimary.withValues(alpha: 0.7),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colors.onPrimary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(PhosphorIconsDuotone.sunHorizon,
                    size: 20, color: colors.onPrimary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _summaryLine(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// Dashboard tile with a left accent bar, an icon disc tinted in the section
/// color, and a large value. Adds depth without competing with the hero.
class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String value;
  final VoidCallback onTap;

  const _StatCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: colors.surface,
        elevation: 0,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: accent.withValues(alpha: 0.18),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.08),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: IntrinsicHeight(
              child: Row(
                children: [
                  // Flush left accent stripe — Material's clipBehavior rounds
                  // the corners; bar itself stays straight so it doesn't pinch.
                  Container(width: 5, color: accent),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            accent.withValues(alpha: 0.22),
                            accent.withValues(alpha: 0.10),
                          ],
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 22, color: accent),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      value,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Icon(Icons.chevron_right, color: colors.outline),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
