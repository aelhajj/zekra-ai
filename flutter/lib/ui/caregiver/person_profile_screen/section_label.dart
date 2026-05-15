import 'package:flutter/material.dart';

class SectionLabel extends StatelessWidget {
  final String label;
  final int? count;
  const SectionLabel({super.key, required this.label, this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: theme.textTheme.titleLarge),
        if (count != null) ...[
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
