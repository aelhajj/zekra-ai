import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../auth/settings_repository.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../patient/chat_tab.dart';
import '../patient/identify_tab.dart';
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
                _ActionTile(
                  icon: Icons.camera_alt_outlined,
                  label: "Who's with me?",
                  description: 'Take a photo to remember a face',
                  onTap: () => _openIdentify(context),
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

  void _openIdentify(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text("Who's with me?")),
          body: const IdentifyTab(),
        ),
      ),
    );
  }

  void _openChat(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Chat')),
          body: const ChatTab(),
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
