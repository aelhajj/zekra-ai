import 'dart:io';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../models/entities.dart';
import '../../shared/gradient_avatar.dart';

/// Editorial-feel memory card. Per-memory tinted gradient hero strip (hashed
/// from title), big serif-weight title, date/people chip line, optional
/// photo thumbnail, stack of overlapping people avatars, soft shadow. Tap
/// opens the edit page; long-press reveals the destructive action so the
/// list stays calm.
class MemoryTile extends StatelessWidget {
  final MemoryEntity memory;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const MemoryTile({
    super.key,
    required this.memory,
    required this.onEdit,
    required this.onDelete,
  });

  static const _heroGradients = <List<Color>>[
    [Color(0xFFFFB088), Color(0xFFEDA0AA)], // peach → rose
    [Color(0xFFCFB8F2), Color(0xFFA589D9)], // soft lavender
    [Color(0xFFAEC8F0), Color(0xFFD4BFE6)], // sky → orchid
    [Color(0xFFFFD194), Color(0xFFE0AAD8)], // honey → mauve
    [Color(0xFF9AD9C2), Color(0xFFAEC8F0)], // mint → sky
    [Color(0xFFF7A8C0), Color(0xFFFFC9A0)], // rose → apricot
  ];

  static int _hash(String s) {
    var h = 0;
    for (final c in s.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h;
  }

  String? _formatDate() {
    final raw = memory.date;
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    const months = [
      'Jan','Feb','Mar','Apr','May','Jun',
      'Jul','Aug','Sep','Oct','Nov','Dec',
    ];
    return '${months[parsed.month - 1]} ${parsed.day}, ${parsed.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final people = memory.people.toList();
    final photo = memory.photo.target;
    final gradient = _heroGradients[_hash(memory.title) % _heroGradients.length];
    final dateLabel = _formatDate();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Material(
        color: colors.surface,
        elevation: 0,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.30),
            ),
            boxShadow: [
              BoxShadow(
                color: gradient.last.withValues(alpha: 0.18),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: InkWell(
            onTap: onEdit,
            onLongPress: () => _confirmDelete(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ─── Hero strip ───
                SizedBox(
                  height: 96,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: photo != null
                            ? Image.file(File(photo.filePath), fit: BoxFit.cover)
                            : DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: gradient,
                                  ),
                                ),
                              ),
                      ),
                      if (dateLabel != null)
                        Positioned(
                          top: 10,
                          right: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.30),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              dateLabel,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // ─── Body ───
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'MEMORY${people.isNotEmpty ? " · WITH ${people.length} ${people.length == 1 ? 'PERSON' : 'PEOPLE'}" : ""}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        memory.title.isEmpty ? '(untitled)' : memory.title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          height: 1.2,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (memory.description.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          memory.description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (people.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _AvatarStack(
                              names: people.map((p) => p.name).toList(),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                people.map((p) => p.name).join(', '),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Remove memory',
                              icon: Icon(
                                PhosphorIconsRegular.trash,
                                size: 20,
                                color: colors.outline,
                              ),
                              onPressed: () => _confirmDelete(context),
                            ),
                          ],
                        ),
                      ] else
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              tooltip: 'Remove memory',
                              icon: Icon(
                                PhosphorIconsRegular.trash,
                                size: 20,
                                color: colors.outline,
                              ),
                              onPressed: () => _confirmDelete(context),
                            ),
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

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove memory?'),
        content: Text(
          'Remove "${memory.title}"? This can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) onDelete();
  }
}

class _AvatarStack extends StatelessWidget {
  final List<String> names;
  const _AvatarStack({required this.names});

  @override
  Widget build(BuildContext context) {
    final visible = names.take(3).toList();
    const size = 30.0;
    const overlap = 18.0;
    final width = size + overlap * (visible.length - 1).clamp(0, 999);
    return SizedBox(
      width: width,
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < visible.length; i++)
            Positioned(
              left: overlap * i,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surface,
                    width: 2,
                  ),
                ),
                child: GradientAvatar(seed: visible[i], size: size),
              ),
            ),
        ],
      ),
    );
  }
}
