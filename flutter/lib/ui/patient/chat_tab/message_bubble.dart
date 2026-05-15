import 'dart:io';

import 'package:flutter/material.dart';

import '../../../agent/tools.dart';
import 'attachment_cards.dart';
import 'capabilities_card.dart';
import 'display_message.dart';

class MessageBubble extends StatelessWidget {
  final DisplayMessage message;
  const MessageBubble({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    if (message.role == 'capabilities') return const CapabilitiesCard();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isUser = message.role == 'user';

    final hasText = message.text.isNotEmpty;
    final speaker = isUser ? 'You' : 'Zekra';
    final semanticLabel = hasText
        ? '$speaker said: ${message.text}'
        : '$speaker shared a photo';

    final bubble = Semantics(
      label: semanticLabel,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: hasText ? 12 : 8,
        ),
        decoration: BoxDecoration(
          color: isUser
              ? colors.primaryContainer
              : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.imagePath != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(message.imagePath!),
                  height: 160,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            if (hasText) ...[
              if (message.imagePath != null) const SizedBox(height: 8),
              Text(
                message.text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: isUser ? colors.onPrimaryContainer : colors.onSurface,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final attachmentWidgets = <Widget>[
      for (final attachment in message.attachments)
        if (attachment is MemoryAttachment)
          MemoryAttachmentCard(attachment: attachment)
        else if (attachment is PersonAttachment &&
            attachment.photoPaths.isNotEmpty)
          PersonAttachmentCard(attachment: attachment)
        else if (attachment is MapHomeAttachment)
          MapHomeAttachmentCard(attachment: attachment)
        else if (attachment is CaregiverCallAttachment)
          CaregiverCallAttachmentCard(attachment: attachment),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.8,
          ),
          child: Column(
            crossAxisAlignment: isUser
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              bubble,
              for (final widget in attachmentWidgets) ...[
                const SizedBox(height: 8),
                widget,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class TypingIndicator extends StatelessWidget {
  const TypingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Thinking...',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
