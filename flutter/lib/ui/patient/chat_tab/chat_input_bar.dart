import 'package:flutter/material.dart';

class ChatInputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool sending;
  final bool listening;
  final bool speakReplies;
  final Future<void> Function() onSend;
  final Future<void> Function() onCameraTap;
  final Future<void> Function() onMicTap;
  final Future<void> Function() onSpeakerTap;

  const ChatInputBar({
    super.key,
    required this.controller,
    required this.sending,
    required this.listening,
    required this.speakReplies,
    required this.onSend,
    required this.onCameraTap,
    required this.onMicTap,
    required this.onSpeakerTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: colors.surface,
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.1),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          Semantics(
            label: 'Take a photo to identify someone',
            child: IconButton(
              onPressed: sending ? null : onCameraTap,
              icon: Icon(Icons.camera_alt, size: 28, color: colors.primary),
            ),
          ),
          Semantics(
            label: listening ? 'Stop voice input' : 'Voice input',
            button: true,
            child: IconButton(
              onPressed: sending ? null : onMicTap,
              icon: Icon(
                listening ? Icons.mic : Icons.mic_none,
                size: 28,
                color: listening ? colors.error : colors.primary,
              ),
            ),
          ),
          Semantics(
            label: speakReplies ? 'Mute Zekra' : 'Read replies aloud',
            button: true,
            child: IconButton(
              onPressed: onSpeakerTap,
              icon: Icon(
                speakReplies ? Icons.volume_up : Icons.volume_off,
                size: 28,
                color: speakReplies ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              label: 'Type your message',
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: 'Ask me anything...',
                  hintStyle: theme.textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: 'Send message',
            child: FilledButton(
              onPressed: sending ? null : onSend,
              style: FilledButton.styleFrom(
                minimumSize: const Size(56, 56),
                padding: EdgeInsets.zero,
              ),
              child: const Icon(Icons.send, size: 24),
            ),
          ),
        ],
      ),
    );
  }
}
