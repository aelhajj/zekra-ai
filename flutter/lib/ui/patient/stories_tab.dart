import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../agent/tool_attachments.dart';
import '../../data/zekra_providers.dart';
import '../../models/entities.dart';
import '../../services/tts_service.dart';
import '../shared/patient_copy.dart';
import '../shared/theme.dart';
import 'memory_detail_screen.dart';

/// Patient reminiscence home: today-in-history hero plus older entries
/// grouped by recency. Copy is always declarative.
class StoriesTab extends ConsumerWidget {
  const StoriesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memoriesAsync = ref.watch(allMemoriesProvider);

    return memoriesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not load stories: $e')),
      data: (all) {
        // Stories is photo-first by design — a story without an image reads
        // as half-finished on a screen meant to feel like a photo album.
        // Caregivers see every memory (photo or not) in the caregiver list.
        final withPhoto = all.where((m) => m.photo.target != null);
        // Pre-parse once — skip rows with unparseable date strings so a
        // bogus value can't crash the bucketing loop below.
        final dated = <(MemoryEntity, DateTime)>[];
        for (final m in withPhoto) {
          final iso = m.date;
          if (iso == null || iso.length < 10) continue;
          final d = DateTime.tryParse(iso);
          if (d == null) continue;
          dated.add((m, d));
        }
        dated.sort((a, b) => b.$2.compareTo(a.$2));

        if (dated.isEmpty) {
          return const _EmptyState();
        }

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final onThisDay = <MemoryEntity>[];
        final older = <(MemoryEntity, DateTime)>[];
        for (final (m, d) in dated) {
          if (d.month == today.month &&
              d.day == today.day &&
              d.year < today.year) {
            onThisDay.add(m);
          } else if (d.isBefore(today)) {
            older.add((m, d));
          }
        }

        // Buckets: inclusive lower / exclusive upper from today.
        final buckets = <String, List<MemoryEntity>>{
          'Earlier this week': [],
          'This month': [],
          'This year': [],
          'Years ago': [],
        };
        for (final (m, d) in older) {
          final days = today.difference(d).inDays;
          if (days <= 7) {
            buckets['Earlier this week']!.add(m);
          } else if (days <= 30) {
            buckets['This month']!.add(m);
          } else if (days <= 365) {
            buckets['This year']!.add(m);
          } else {
            buckets['Years ago']!.add(m);
          }
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (onThisDay.isNotEmpty) ...[
              _OnThisDayHero(memory: onThisDay.first, today: today)
                  .animate()
                  .fadeIn(duration: 420.ms)
                  .slideY(begin: 0.06, end: 0, curve: Curves.easeOutCubic),
              if (onThisDay.length > 1) ...[
                gapMedium,
                _SectionHeader(label: 'Also from this day'),
                gapSmall,
                for (final m in onThisDay.skip(1))
                  _StoryRow(memory: m, today: today),
              ],
              gapLarge,
            ] else
              // No on-this-day hit — show a gentler hero pulling from the
              // most-recent older entry so the tab never feels empty.
              if (older.isNotEmpty) ...[
                _RecentHero(memory: older.first.$1, today: today)
                    .animate()
                    .fadeIn(duration: 420.ms)
                    .slideY(begin: 0.06, end: 0, curve: Curves.easeOutCubic),
                gapLarge,
              ],
            for (final entry in buckets.entries)
              if (entry.value.isNotEmpty) ...[
                _SectionHeader(label: entry.key),
                gapSmall,
                for (final m in entry.value)
                  _StoryRow(
                    key: ValueKey(m.uid),
                    memory: m,
                    today: today,
                  ),
                gapMedium,
              ],
            const SizedBox(height: 16),
            Center(
              child: Text(
                patientMemoriesWithLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(PhosphorIconsDuotone.bookOpenText,
                size: 56, color: theme.colorScheme.onSurfaceVariant),
            gapMedium,
            Text(
              'Your stories will show here.',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            gapSmall,
            Text(
              'Ask your caregiver to add a few — photos and places you love.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader({required this.label});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
      child: Text(
        label,
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

/// Big warm card framed as: "Today, X years ago — TITLE. DESCRIPTION".
/// Declarative. Never asks. Photo fills the top; text underneath.
class _OnThisDayHero extends StatefulWidget {
  final MemoryEntity memory;
  final DateTime today;
  const _OnThisDayHero({required this.memory, required this.today});

  @override
  State<_OnThisDayHero> createState() => _OnThisDayHeroState();
}

class _OnThisDayHeroState extends State<_OnThisDayHero> {
  final _tts = TtsService();
  bool _speaking = false;

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  Future<void> _toggleSpeak() async {
    if (_speaking) {
      await _tts.stop();
      if (mounted) setState(() => _speaking = false);
      return;
    }
    final m = widget.memory;
    final d = DateTime.parse(m.date!);
    final years = widget.today.year - d.year;
    final leadIn = 'Today, ${_yearsAgoPhrase(years)}.';
    final parts = <String>[leadIn, '${m.title}.'];
    if (m.description.isNotEmpty) parts.add(m.description);
    final people = _peopleLine(m);
    if (people.isNotEmpty) parts.add(people);
    if (mounted) setState(() => _speaking = true);
    await _tts.speak(parts.join(' '));
    if (mounted) setState(() => _speaking = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memory = widget.memory;
    final d = DateTime.parse(memory.date!);
    final years = widget.today.year - d.year;
    final leadIn = 'Today, ${_yearsAgoPhrase(years)}';
    final photoPath = memory.photo.target?.filePath;
    final isDark = theme.brightness == Brightness.dark;
    final cardFill =
        isDark ? const Color(0xFF3A2E4E) : const Color(0xFFEDE4F8);
    final titleColor =
        isDark ? const Color(0xFFE5D4F2) : const Color(0xFF43135A);
    final descColor = isDark
        ? const Color(0xFFCDB9DD)
        : const Color(0xFF43135A).withValues(alpha: 0.85);
    final peopleColor =
        isDark ? const Color(0xFFB8A0D2) : const Color(0xFF6B4E8C);

    return Material(
      color: cardFill,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetail(context, memory),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (photoPath != null)
              AspectRatio(
                aspectRatio: 16 / 10,
                child: Image.file(File(photoPath), fit: BoxFit.cover),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          leadIn.toUpperCase(),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.primary,
                            letterSpacing: 1.1,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      // Speaker — taps to read the story aloud. Stays
                      // patient-safe: stops the moment the patient taps
                      // again.
                      IconButton(
                        onPressed: _toggleSpeak,
                        iconSize: 24,
                        tooltip: _speaking
                            ? 'Stop reading'
                            : 'Read this story',
                        icon: Icon(
                          _speaking
                              ? Icons.stop_circle
                              : Icons.volume_up_rounded,
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    memory.title,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: titleColor,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  if (memory.description.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      memory.description,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: descColor,
                        height: 1.4,
                      ),
                    ),
                  ],
                  if (_peopleLine(memory).isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      _peopleLine(memory),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: peopleColor,
                        fontStyle: FontStyle.italic,
                      ),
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

/// Lighter hero shown when there's no on-this-day hit. Frames the most-recent
/// past entry as a gentle "from DATE" callout — no "remember" wording.
class _RecentHero extends StatelessWidget {
  final MemoryEntity memory;
  final DateTime today;
  const _RecentHero({required this.memory, required this.today});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photoPath = memory.photo.target?.filePath;
    return Material(
      color: colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetail(context, memory),
        child: Row(
          children: [
            if (photoPath != null)
              SizedBox(
                width: 140,
                height: 140,
                child: Image.file(File(photoPath), fit: BoxFit.cover),
              )
            else
              SizedBox(
                width: 140,
                height: 140,
                child: Container(
                  color: colors.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Icon(PhosphorIconsDuotone.heart,
                      size: 36, color: colors.primary),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _humanDate(memory.date!).toUpperCase(),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.primary,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      memory.title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (memory.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        memory.description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StoryRow extends StatelessWidget {
  final MemoryEntity memory;
  final DateTime today;
  const _StoryRow({super.key, required this.memory, required this.today});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photoPath = memory.photo.target?.filePath;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openDetail(context, memory),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                if (photoPath != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.file(File(photoPath),
                        width: 64, height: 64, fit: BoxFit.cover),
                  )
                else
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(PhosphorIconsDuotone.heart,
                        color: colors.primary),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(memory.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        _humanDate(memory.date!),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _yearsAgoPhrase(int years) =>
    years == 1 ? 'one year ago' : '$years years ago';

String _peopleLine(MemoryEntity m) {
  final names =
      m.people.map((p) => p.name.split(' ').first).where((n) => n.isNotEmpty);
  if (names.isEmpty) return '';
  final list = names.toList();
  if (list.length == 1) return 'With ${list.first}.';
  if (list.length == 2) return 'With ${list[0]} and ${list[1]}.';
  return 'With ${list.take(list.length - 1).join(', ')}, and ${list.last}.';
}

String _humanDate(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

void _openDetail(BuildContext context, MemoryEntity m) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MemoryDetailScreen(
        attachment: MemoryAttachment(
          memoryUid: m.uid,
          memoryTitle: m.title,
          memoryDate: m.date,
          memoryDescription: m.description,
          photoPath: m.photo.target?.filePath,
        ),
      ),
    ),
  );
}
