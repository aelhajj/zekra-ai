import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../shared/theme.dart';
import 'caregiver_shell.dart';
import 'mode_transition.dart';
import 'onboarding_flow.dart';
import 'patient_shell.dart';

// Root of the dual-mode app. Watches AppMode and swaps between onboarding,
// patient, and caregiver shells with a visible cross-fade. Caregiver mode
// overrides the local Theme so the handoff is visually obvious.

class ZekraShell extends ConsumerWidget {
  const ZekraShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appModeProvider);

    return AnimatedSwitcher(
      duration: modeTransitionDuration,
      transitionBuilder: modeTransition,
      child: KeyedSubtree(
        key: ValueKey(mode),
        child: switch (mode) {
          AppMode.onboarding => const OnboardingFlow(),
          AppMode.patient => const PatientShell(),
          AppMode.caregiver => Theme(
              data: adminTheme(),
              child: const CaregiverShell(),
            ),
        },
      ),
    );
  }
}
