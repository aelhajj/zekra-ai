import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../auth/app_mode.dart';
import '../../auth/settings_repository.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/speech_service.dart';
import '../patient/chat_tab.dart';
import '../patient/today_tab.dart';
import '../shared/theme.dart';
import 'pin_pad.dart';

const _hiddenLongPressDuration = Duration(seconds: 2);

// Patient-facing root. Phase 5 wires the shell skeleton — Phase 6 will polish
// the orientation home. No back-navigation, no settings menu, no gear icon.
// The greeting header doubles as the hidden caregiver-entry zone (2s press).

class PatientShell extends ConsumerWidget {
  const PatientShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(patientProfileProvider);

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PatientHeader(profile: profile),
                gapMedium,
                _TalkTile(
                  onTranscript: (text) =>
                      _openChat(context, initialMessage: text),
                ),
                _ActionTile(
                  icon: Icons.camera_alt_outlined,
                  label: "Who's with me?",
                  description: 'Take a photo to remember a face',
                  // Route through chat so the model dispatches the
                  // `whos_with_me` tool itself and replies in the
                  // conversation — same path as the chat tab's camera
                  // button. Drops the side-screen IdentifyTab UX in favour
                  // of one organic flow.
                  onTap: () => _openChat(context, initialMessage: "Who's with me?"),
                ),
                _ActionTile(
                  icon: Icons.chat_bubble_outline,
                  label: 'Chat',
                  description: 'Ask Zekra anything',
                  onTap: () => _openChat(context),
                ),
                gapMedium,
                const Expanded(child: _TodaySection()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openChat(BuildContext context, {String? initialMessage}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Chat')),
          body: ChatTab(initialMessage: initialMessage),
        ),
      ),
    );
  }

}

class _PatientHeader extends ConsumerWidget {
  final PatientProfileEntity? profile;

  const _PatientHeader({required this.profile});

  String _greeting(PatientProfileEntity? profile) {
    final name = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : profile?.name ?? '';
    if (name.isEmpty) return 'Hello';
    return 'Hello, $name';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dateLine = _formatToday();

    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(duration: _hiddenLongPressDuration),
          (instance) {
            instance.onLongPress = () => _maybeShowCaregiverEntry(context, ref);
          },
        ),
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(dateLine,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      )),
                  const SizedBox(height: 8),
                  Text(_greeting(profile), style: theme.textTheme.displayLarge),
                ],
              ),
            ),
            SvgPicture.asset(
              'assets/icons/small_logo.svg',
              width: 56,
              height: 56,
            ),
          ],
        ),
      ),
    );
  }
}

String _formatToday() {
  final now = DateTime.now();
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  const weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday',
    'Friday', 'Saturday', 'Sunday',
  ];
  return '${weekdays[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.label,
    required this.description,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(icon, size: 48, color: colors.primary),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 4),
                    Text(description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        )),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 32, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// Press-and-hold dictation tile. Primary CTA on the patient home for the
/// "I can't type any more, just want to ask" case. Press → mic opens, partial
/// transcript shown live. Release → final transcript routes into [ChatTab]
/// via its existing `initialMessage` auto-send path, so the patient never
/// touches a Send button.
///
/// Owns its own [SpeechService] — cheap to construct, lazy-inits on the
/// first press so the mic permission prompt fires only when actually needed.
class _TalkTile extends StatefulWidget {
  final void Function(String transcript) onTranscript;
  const _TalkTile({required this.onTranscript});

  @override
  State<_TalkTile> createState() => _TalkTileState();
}

enum _TalkState { idle, listening }

class _TalkTileState extends State<_TalkTile> {
  final _speech = SpeechService();
  String _partial = '';
  _TalkState _state = _TalkState.idle;

  @override
  void dispose() {
    _speech.cancel();
    super.dispose();
  }

  /// Tap-to-toggle, mirroring the chat tab's mic. First tap arms the
  /// recognizer (3s silence auto-stops, same dementia-friendly window we
  /// tuned for chat); second tap mid-listen cancels without sending.
  ///
  /// The previous press-and-hold pattern raced badly with the speech
  /// service — a tap too short to register as a "hold" started and stopped
  /// before the platform recognizer engaged, leaving the tile stuck in
  /// "Sending…" or firing an empty transcript.
  Future<void> _onTap() async {
    // ANY tap that isn't on an idle tile cancels the in-flight session and
    // resets to idle. Without this the tile got "stuck" in `processing` if
    // the chat handoff happened but the user navigated back without the
    // session being torn down — `processing` is a transient state, not a
    // long-lived one, so a tap is the right way out.
    if (_state != _TalkState.idle) {
      setState(() => _state = _TalkState.idle);
      await _speech.cancel();
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _state = _TalkState.listening;
      _partial = '';
    });
    await _speech.start(
      pauseFor: const Duration(seconds: 3),
      listenFor: const Duration(seconds: 60),
      onPartial: (partial) {
        if (mounted) setState(() => _partial = partial);
      },
      onFinal: (text) {
        if (!mounted) return;
        final trimmed = text.trim();
        if (trimmed.isEmpty) {
          setState(() => _state = _TalkState.idle);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Didn't catch that — try again"),
              duration: Duration(seconds: 3),
            ),
          );
          return;
        }
        // Hand off to chat and immediately drop back to idle. The chat
        // route is pushed on top, so the user doesn't see the tile until
        // they come back — and when they do, it's ready for the next tap
        // instead of stuck in "Sending…".
        widget.onTranscript(trimmed);
        setState(() => _state = _TalkState.idle);
      },
      onError: (message) {
        if (!mounted) return;
        setState(() => _state = _TalkState.idle);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 3),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = _state == _TalkState.listening;
    final tileColor = active ? colors.error : colors.primary;
    final onTileColor = active ? colors.onError : colors.onPrimary;

    final label = switch (_state) {
      _TalkState.idle => 'Tap to talk',
      _TalkState.listening => 'Listening… tap to cancel',
    };

    return GestureDetector(
      onTap: _onTap,
      child: Semantics(
        button: true,
        label: 'Tap to talk to Zekra',
        child: Card(
          color: tileColor,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
            child: Row(
              children: [
                Icon(
                  active ? Icons.mic : Icons.mic_none,
                  size: 64,
                  color: onTileColor,
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.headlineLarge
                            ?.copyWith(color: onTileColor),
                      ),
                      if (active && _partial.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          _partial,
                          style: theme.textTheme.bodyLarge
                              ?.copyWith(color: onTileColor),
                        ),
                      ],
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
}

class _TodaySection extends StatelessWidget {
  const _TodaySection();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: TodayTab(),
    );
  }
}

// ─── Hidden caregiver entry ─────────────────────────────────────────────────

Future<void> _maybeShowCaregiverEntry(BuildContext context, WidgetRef ref) async {
  // Try biometric first if enabled, otherwise go straight to PIN pad.
  final settings = SettingsRepository(ref.read(zekraStoreProvider)).get();
  if (settings != null && settings.biometricEnabled) {
    final biometric = ref.read(biometricServiceProvider);
    final available = await biometric.isAvailable();
    if (available) {
      final ok = await biometric.authenticate();
      if (ok) {
        ref.read(appModeProvider.notifier).enterCaregiverModeViaBiometric();
        return;
      }
    }
  }
  if (!context.mounted) return;
  await _showCaregiverPinSheet(context, ref);
}

Future<void> _showCaregiverPinSheet(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => _CaregiverPinSheet(parentRef: ref),
  );
}

class _CaregiverPinSheet extends StatefulWidget {
  final WidgetRef parentRef;

  const _CaregiverPinSheet({required this.parentRef});

  @override
  State<_CaregiverPinSheet> createState() => _CaregiverPinSheetState();
}

class _CaregiverPinSheetState extends State<_CaregiverPinSheet> {
  String? _error;
  DateTime? _lockedUntil;

  Future<PinPadResult> _onSubmit(String pin) async {
    final outcome = widget.parentRef
        .read(appModeProvider.notifier)
        .enterCaregiverMode(pin);

    if (outcome is PinAttemptSuccess) {
      if (mounted) Navigator.of(context).pop();
      return PinPadResult.accepted;
    }
    if (outcome is PinAttemptLockedOut) {
      setState(() {
        _lockedUntil = outcome.until;
        _error = null;
      });
      return PinPadResult.clear;
    }
    if (outcome is PinAttemptWrong) {
      setState(() {
        _error = outcome.remainingBeforeLockout > 0
            ? 'Wrong PIN — ${outcome.remainingBeforeLockout} attempts left'
            : 'Wrong PIN';
      });
      return PinPadResult.clear;
    }
    return PinPadResult.clear;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: PinPad(
        title: 'Caregiver PIN',
        subtitle: 'Enter the 4-digit caregiver PIN to manage settings.',
        errorMessage: _error,
        lockedUntil: _lockedUntil,
        onCancel: () => Navigator.of(context).pop(),
        onSubmit: _onSubmit,
      ),
    );
  }
}
