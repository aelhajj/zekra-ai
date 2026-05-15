import 'dart:io';

import 'package:flutter/material.dart';

import '../../../vision/exif.dart';

class PhotoPickerTile extends StatelessWidget {
  final String? photoPath;
  final PhotoMetadata? metadata;
  final VoidCallback onPick;
  final VoidCallback onClear;

  const PhotoPickerTile({
    super.key,
    required this.photoPath,
    required this.metadata,
    required this.onPick,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (photoPath == null) {
      return OutlinedButton.icon(
        onPressed: onPick,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('Attach a photo'),
      );
    }
    final exifLines = <String>[];
    final m = metadata;
    if (m != null) {
      if (m.dateTaken != null) exifLines.add('Taken ${m.dateTaken}');
      if (m.gpsLatitude != null && m.gpsLongitude != null) {
        exifLines.add(
          'GPS ${m.gpsLatitude!.toStringAsFixed(4)}, '
          '${m.gpsLongitude!.toStringAsFixed(4)}',
        );
      }
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Image.file(File(photoPath!), fit: BoxFit.cover),
          ),
          if (exifLines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Text(
                exifLines.join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Row(
            children: [
              TextButton.icon(
                onPressed: onPick,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Replace'),
              ),
              TextButton.icon(
                onPressed: onClear,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
