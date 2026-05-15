import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../auth/app_mode.dart';
import '../../auth/settings_repository.dart';
import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/speech_service.dart';
import '../patient/chat_tab.dart';
import '../patient/help_screen.dart';
import '../patient/stories_tab.dart';
import '../patient/today_tab.dart';
import '../shared/theme.dart';
import 'pin_pad.dart';

const _hiddenLongPressDuration = Duration(seconds: 2);

// Patient-facing root. Phase 5 wires the shell skeleton — Phase 6 will polish
// the orientation home. No back-navigation, no settings menu, no gear icon.
// The greeting header doubles as the hidden caregiver-entry zone (2s press).

class PatientShell extends ConsumerStatefulWidget {
  const PatientShell({super.key});

  @override
  ConsumerState<PatientShell> createState() => _PatientShellState();
}

class _PatientShellState extends ConsumerState<PatientShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(patientProfileProvider);
    // True iff the People graph has at least one non-SELF entry. Drives
    // whether the "Who's with me?" camera tile is enabled — tapping it with
    // an empty profile would just dispatch `whos_with_me` → STEP=empty_profile
    // → confusing "I don't see anyone with you" reply, when the real answer
    // is "ask your caregiver to add people first". Disabling the tile makes
    // that constraint visible rather than buried in the assistant's prose.
    //
    // Watch `relationGraphSnapshotProvider` so the tile flips live when the
    // caregiver adds the first family member from the caregiver side — a
    // plain `store.listPeople()` here would only run once at first build
    // and stay stale. `relationGraphSnapshotProvider` is the same broadcast
    // controller pattern as the other Riverpod providers (see
    // [project-objectbox-watch-freshness] memory).
    final graphAsync = ref.watch(relationGraphSnapshotProvider);
    final store = ref.watch(zekraStoreProvider);
    final hasFamily = graphAsync.maybeWhen(
      data: (snapshot) => store.listPeople().any((p) => !p.isSelf),
      orElse: () => store.listPeople().any((p) => !p.isSelf),
    );

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header (greeting + hidden long-press to caregiver) stays
                // visible across both tabs so the patient never loses the
                // "today is X" orientation cue.
                _PatientHeader(profile: profile),
                gapMedium,
                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      _TodayBody(
                        hasFamily: hasFamily,
                        onTalk: (text) =>
                            _openChat(context, initialMessage: text),
                        onIdentify: () =>
                            _openChat(context, initialMessage: "Who's with me?"),
                        onHelp: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const HelpScreen(),
                          ),
                        ),
                      ),
                      const StoriesTab(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        // Two fat tabs with persistent labels + icons (AbilityNet dementia
        // navigation guidance). Selected tab carries a fill icon so the
        // patient can see "you are here" without re-reading labels.
        bottomNavigationBar: NavigationBar(
          height: 78,
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(PhosphorIconsRegular.sun, size: 26),
              selectedIcon: Icon(PhosphorIconsFill.sun, size: 26),
              label: 'Today',
            ),
            NavigationDestination(
              icon: Icon(PhosphorIconsRegular.heart, size: 26),
              selectedIcon: Icon(PhosphorIconsFill.heart, size: 26),
              label: 'Stories',
            ),
          ],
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

class _TodayBody extends StatelessWidget {
  final bool hasFamily;
  final void Function(String?) onTalk;
  final VoidCallback onIdentify;
  final VoidCallback onHelp;

  const _TodayBody({
    required this.hasFamily,
    required this.onTalk,
    required this.onIdentify,
    required this.onHelp,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Single talk entry — taps OR a held-mic both end in the same
        // ChatTab. No separate "Chat" tile: it was a duplicate path to
        // the same agent, and an extra tile dilutes the single-task
        // focus principle (AbilityNet, PMC concept analysis).
        _TalkTile(onTranscript: onTalk)
            .animate()
            .fadeIn(duration: 350.ms)
            .slideY(
              begin: 0.08,
              end: 0,
              duration: 350.ms,
              curve: Curves.easeOutCubic,
            ),
        // Hide the tile entirely when the caregiver hasn't added
        // anyone yet — a disabled tile is still a visual element on a
        // screen meant to minimise cognitive load.
        if (hasFamily)
          _ActionTile(
            icon: PhosphorIconsDuotone.camera,
            label: "Who's with me?",
            description: 'Snap a photo and I’ll tell you',
            tint: const Color(0xFFB8CFEA),
            onTap: onIdentify,
          ).animate().fadeIn(delay: 100.ms, duration: 350.ms).slideY(
                begin: 0.08,
                end: 0,
                delay: 100.ms,
                duration: 350.ms,
                curve: Curves.easeOutCubic,
              ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: OutlinedButton.icon(
            onPressed: onHelp,
            icon: Icon(PhosphorIconsDuotone.shieldCheck,
                size: 22, color: const Color(0xFF8A6E9C)),
            label: const Text(
              'I need help',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Color(0xFF8A6E9C),
              ),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              side: const BorderSide(color: Color(0xFFC7B2D8), width: 1.5),
            ),
          ),
        ).animate().fadeIn(delay: 180.ms, duration: 350.ms),
        const SizedBox(height: 8),
        const Expanded(child: _TodaySection()),
      ],
    );
  }
}

class _PatientHeader extends ConsumerWidget {
  final PatientProfileEntity? profile;

  const _PatientHeader({required this.profile});

  // Time-of-day aware greeting. Patients with dementia rely on consistent
  // cues to anchor orientation; "Good morning" reads as a check that
  // matches whatever light is outside their window, "Hello" never does.
  String _greeting(PatientProfileEntity? profile) {
    final name = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : profile?.name ?? '';
    final hour = DateTime.now().hour;
    final lead = hour < 5
        ? 'Hello'
        : hour < 12
            ? 'Good morning'
            : hour < 17
                ? 'Good afternoon'
                : hour < 22
                    ? 'Good evening'
                    : 'Hello';
    if (name.isEmpty) return lead;
    return '$lead, $name';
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
              width: 72,
              height: 72,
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
  final Color tint;

  const _ActionTile({
    required this.icon,
    required this.label,
    required this.description,
    required this.onTap,
    required this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final iconFg =
        ThemeData.estimateBrightnessForColor(tint) == Brightness.dark
            ? Colors.white
            : colors.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: tint,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, size: 28, color: iconFg),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          )),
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
    final onTileColor = active ? colors.onError : colors.onPrimary;

    final label = switch (_state) {
      _TalkState.idle => 'Tap to talk',
      _TalkState.listening => 'Listening… tap to cancel',
    };

    // Warm, friendly. Subtle two-stop gradient for depth without being flashy
    // — top-left a touch deeper than bottom-right, lit-from-below feel.
    // Listening state shifts to coral so the active state is unambiguous but
    // still inviting, not alarming.
    final gradientColors = active
        ? const [Color(0xFFD9694E), Color(0xFFE38B72)]
        : const [Color(0xFF6E4D8A), Color(0xFF8B6BA8)];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        elevation: 2,
        shadowColor: gradientColors.first.withValues(alpha: 0.25),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: gradientColors,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: InkWell(
            onTap: _onTap,
            child: Semantics(
              button: true,
              label: 'Tap to talk to Zekra',
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
                child: Row(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        active ? Icons.mic : Icons.mic_none,
                        size: 32,
                        color: onTileColor,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label,
                            style: theme.textTheme.headlineMedium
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
