import 'package:flutter/material.dart';

class CapabilitiesCard extends StatelessWidget {
  const CapabilitiesCard({super.key});

  static const _items = [
    (Icons.person_search, 'Recognise someone nearby'),
    (Icons.medical_services, 'Check or log your medication'),
    (Icons.alarm, 'Mark a reminder done'),
    (Icons.calendar_today, "What's on today"),
    (Icons.edit_note, 'Remember something for you'),
    (Icons.info_outline, 'Tell you about someone you know'),
    (Icons.home, 'Help you find your way home'),
    (Icons.phone_in_talk, 'Contact your caregiver'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Here\'s what I can help with:',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              for (final (icon, label) in _items) ...[
                Row(
                  children: [
                    Icon(icon, size: 18, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
