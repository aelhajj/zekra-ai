import 'package:flutter/material.dart';

import '../../shared/theme.dart';

class EmptyChat extends StatelessWidget {
  const EmptyChat({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Center(
      child: Padding(
        padding: edgeInsets,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 80,
              color: colors.outlineVariant,
            ),
            gapMedium,
            Text(
              'Hi! I\'m Zekra.',
              style: theme.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            gapSmall,
            Text(
              'Ask me about people you know,\nyour schedule, or anything else.',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
