import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../../../agent/tools.dart';
import '../../shared/theme.dart';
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
    final isUser = message.role == 'user';

    final hasText = message.text.isNotEmpty;
    final speaker = isUser ? 'You' : 'Zekra';
    final semanticLabel = hasText
        ? '$speaker said: ${message.text}'
        : '$speaker shared a photo';

    // Hand-picked bubble palette — both halves of the dialogue.
    //   light → muted dusty lavender (user) + mid lavender (bot)
    //   dark  → Catppuccin Mocha Mauve (user) + Surface0 (bot)
    // Both keep 4.5:1+ on body text.
    final isDark = theme.brightness == Brightness.dark;
    final userBubbleFill =
        isDark ? catppuccinMochaMauve : const Color(0xFFE6DCEE);
    final userBubbleText =
        isDark ? catppuccinMochaBase : const Color(0xFF3D1F4A);
    final botBubbleFill =
        isDark ? catppuccinMochaSurface0 : const Color(0xFFD2C2DC);
    final botBubbleText =
        isDark ? catppuccinMochaText : const Color(0xFF3A2F4A);

    final bubble = Semantics(
      label: semanticLabel,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: hasText ? 12 : 8,
        ),
        decoration: BoxDecoration(
          color: isUser ? userBubbleFill : botBubbleFill,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isUser ? 18 : 6),
            bottomRight: Radius.circular(isUser ? 6 : 18),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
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
                  color: isUser ? userBubbleText : botBubbleText,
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
    )
        // First-paint slide + fade — modern messenger micro-interaction.
        // Stays accessible: VoiceOver/TalkBack read the [Semantics] label
        // immediately; the animation just softens visual arrival.
        .animate()
        .fadeIn(duration: const Duration(milliseconds: 220))
        .slideY(
          begin: 0.05,
          end: 0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
  }
}

/// Three-dot bouncing indicator shown while the model is responding.
/// Replaces the "Thinking…" spinner — modern messenger pattern, no
/// reading load on the patient. Screen-reader users still get a useful
/// announcement via the [Semantics] wrapper.
class TypingIndicator extends StatefulWidget {
  const TypingIndicator({super.key});

  @override
  State<TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Zekra is typing',
      liveRegion: true,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? catppuccinMochaSurface0
                  : const Color(0xFFD2C2DC),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(4),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(18),
              ),
            ),
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _Dot(progress: _ctrl.value, index: i, color: colors.primary),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final double progress;
  final int index;
  final Color color;
  const _Dot({
    required this.progress,
    required this.index,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    // Each dot leads the previous one by 1/3 of the loop; sine of the phase
    // gives a smooth up-down-up bounce with the dot fading toward the
    // bottom of its arc.
    final phase = (progress + index / 3.0) % 1.0;
    final s = math.sin(phase * math.pi * 2);
    final lift = -4.0 * s; // negative y = up
    final alpha = 0.45 + 0.55 * ((s + 1) / 2);
    return Transform.translate(
      offset: Offset(0, lift),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: color.withValues(alpha: alpha),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
