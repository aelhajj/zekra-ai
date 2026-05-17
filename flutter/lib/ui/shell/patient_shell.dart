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
import '../../main.dart' show zekraBootToChat;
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
  bool _autoPushedChat = false;

  @override
  void initState() {
    super.initState();
    // ZEKRA_BOOT_TO_CHAT mode: push ChatTab once after first frame so
    // adb-driven probing lands directly in chat with the input field ready.
    // Mic stays OFF (the harness types via `adb input text`).
    if (zekraBootToChat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_autoPushedChat) {
          _autoPushedChat = true;
          _openChat(context);
        }
      });
    }
  }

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
                        onTalk: (text) {
                          // Empty transcript means "tap to talk" — push chat
                          // and let it start listening there. Non-empty would
                          // be an inline transcript handoff (unused now that
                          // the tile no longer captures speech itself).
                          if (text == null || text.isEmpty) {
                            _openChat(context, startListening: true);
                          } else {
                            _openChat(context, initialMessage: text);
                          }
                        },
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

  void _openChat(
    BuildContext context, {
    String? initialMessage,
    bool startListening = false,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Chat')),
          body: ChatTab(
            initialMessage: initialMessage,
            startListening: startListening,
          ),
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
            Opacity(
              // Logo's hard-coded lavender glows against the dark scaffold —
              // dim it a touch so it sits with the rest of the header.
              opacity: theme.brightness == Brightness.dark ? 0.7 : 1.0,
              child: SvgPicture.asset(
                'assets/icons/small_logo.svg',
                width: 72,
                height: 72,
              ),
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

/// Primary home CTA. Tap → push [ChatTab] with `startListening: true` so the
/// mic engages inside chat, not on the tile. Eliminates the previous
/// home-tile speech capture path which raced with the platform recognizer and
/// left the tile stuck in "Sending…". Now the tile is purely a navigation
/// surface — speech lives in one place, the chat screen.
class _TalkTile extends StatelessWidget {
  /// Invoked with empty string — the parent uses that signal to push chat
  /// with `startListening: true`. (Non-empty values are reserved for direct
  /// text handoffs from other entry points.)
  final void Function(String transcript) onTranscript;
  const _TalkTile({required this.onTranscript});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const label = 'Tap to talk';

    // Warm, friendly. Subtle two-stop gradient for depth without being flashy
    // — top-left a touch deeper than bottom-right, lit-from-below feel.
    const gradientColors = [Color(0xFF6E4D8A), Color(0xFF8B6BA8)];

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
            onTap: () {
              HapticFeedback.mediumImpact();
              onTranscript('');
            },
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
                        Icons.mic_none,
                        size: 32,
                        color: colors.onPrimary,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.headlineMedium
                            ?.copyWith(color: colors.onPrimary),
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
