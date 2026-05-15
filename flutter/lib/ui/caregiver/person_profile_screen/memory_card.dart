import 'dart:io';

import 'package:flutter/material.dart';

import '../../../models/entities.dart';

class MemoryCard extends StatelessWidget {
  final MemoryEntity memory;
  const MemoryCard({super.key, required this.memory});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photoPath = memory.photo.target?.filePath;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (photoPath != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(photoPath),
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(memory.title, style: theme.textTheme.titleMedium),
                  if (memory.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(memory.description, style: theme.textTheme.bodyMedium),
                  ],
                  if (memory.date != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      memory.date!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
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
