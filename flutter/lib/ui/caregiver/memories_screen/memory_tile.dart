import 'dart:io';

import 'package:flutter/material.dart';

import '../../../models/entities.dart';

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = memory.people.map((p) => p.name).toList();
    final dateLine = memory.date;
    final photo = memory.photo.target;

    return ListTile(
      leading: photo != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Image.file(File(photo.filePath), fit: BoxFit.cover),
              ),
            )
          : const Icon(Icons.favorite, size: 28),
      title: Text(memory.title, style: theme.textTheme.titleMedium),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (dateLine != null && dateLine.isNotEmpty)
            Text(dateLine, style: theme.textTheme.bodySmall),
          if (names.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final name in names)
                    Chip(
                      label: Text(name),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
            ),
        ],
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
      onTap: onEdit,
      isThreeLine: names.isNotEmpty,
    );
  }
}
