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

    // Today's actionable items, sorted by trigger time. Caregivers think in
    // terms of "what's the next thing" — bare counts answer the wrong
    // question. We render up to 4 reminders + events inline; the rest stay
    // one tap away on the Care plan tab.
    final todayReminders = reminders
        .where((r) => !r.done && _isToday(r.triggerAt))
        .toList()
      ..sort((a, b) => (a.triggerAt ?? '').compareTo(b.triggerAt ?? ''));
    final todayEvents =
        events.where((e) => e.eventDate.startsWith(todayPrefix)).toList()
          ..sort((a, b) => a.eventDate.compareTo(b.eventDate));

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
          _SectionLabel(text: 'Today'),
          _TodayCard(
            reminders: todayReminders,
            events: todayEvents,
            emptyHint: 'Nothing scheduled for today.',
            onJumpToCarePlan: () => onJump(1),
          ),
          const SizedBox(height: 24),
          _SectionLabel(text: 'At a glance'),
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

  static bool _isToday(String? iso) {
    if (iso == null || iso.isEmpty) return false;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    return iso.startsWith(today);
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel({required this.text});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 12),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// Inline list of today's reminders + events. Densified replacement for
/// bare "Pending reminders: 7" / "Events today: 2" stat cards — caregivers
/// can scan what's coming up without leaving the dashboard.
class _TodayCard extends StatelessWidget {
  final List<ReminderEntity> reminders;
  final List<EventEntity> events;
  final String emptyHint;
  final VoidCallback onJumpToCarePlan;

  static const _maxRows = 5;

  const _TodayCard({
    required this.reminders,
    required this.events,
    required this.emptyHint,
    required this.onJumpToCarePlan,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final rows = <Widget>[];
    var shown = 0;
    for (final e in events) {
      if (shown >= _maxRows) break;
      rows.add(_TodayRow(
        icon: PhosphorIconsDuotone.calendarDots,
        accent: colors.secondary,
        time: _clockFrom(e.eventDate),
        title: e.title,
        subtitle: e.location ?? e.description,
      ));
      shown++;
    }
    for (final r in reminders) {
      if (shown >= _maxRows) break;
      rows.add(_TodayRow(
        icon: PhosphorIconsDuotone.bellRinging,
        accent: colors.tertiary,
        time: _clockFrom(r.triggerAt),
        title: r.title,
        subtitle: r.content.isEmpty ? null : r.content,
      ));
      shown++;
    }
    final overflow = (reminders.length + events.length) - shown;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onJumpToCarePlan,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    emptyHint,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final row in rows) row,
              if (overflow > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    '+ $overflow more on Care plan',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _clockFrom(String? iso) {
    if (iso == null || iso.length < 16) return '';
    final t = DateTime.tryParse(iso);
    if (t == null) return '';
    final hour12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
    final m = t.minute.toString().padLeft(2, '0');
    final ampm = t.hour < 12 ? 'AM' : 'PM';
    return '$hour12:$m $ampm';
  }
}

class _TodayRow extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String time;
  final String title;
  final String? subtitle;

  const _TodayRow({
    required this.icon,
    required this.accent,
    required this.time,
    required this.title,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: accent),
          const SizedBox(width: 12),
          SizedBox(
            width: 72,
            child: Text(
              time,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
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
