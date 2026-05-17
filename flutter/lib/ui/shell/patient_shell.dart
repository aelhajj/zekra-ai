import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
                      TodayTab(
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
                        onIdentify: () => _openChat(
                          context,
                          initialMessage: "Who's with me?",
                          initialToolInvoke: 'whos_with_me',
                        ),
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
    String? initialToolInvoke,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Chat')),
          body: ChatTab(
            initialMessage: initialMessage,
            startListening: startListening,
            initialToolInvoke: initialToolInvoke,
          ),
        ),
      ),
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
