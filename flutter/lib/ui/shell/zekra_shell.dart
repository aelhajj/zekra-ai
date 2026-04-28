import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../data/zekra_store.dart';
import '../../memory/recall.dart';
import '../../services/med_schedule_materializer.dart';
import '../../services/notification_service.dart';
import '../patient/dose_due_screen.dart';
import '../shared/theme.dart';
import 'caregiver_shell.dart';
import 'mode_transition.dart';
import 'onboarding_flow.dart';
import 'patient_shell.dart';

// Root of the dual-mode app. Watches AppMode and swaps between onboarding,
// patient, and caregiver shells with a visible cross-fade. Caregiver mode
// overrides the local Theme so the handoff is visually obvious.
//
// Also owns the only WidgetsBindingObserver in the app: on resume (and at
// first build) it tops up the rolling 14-day notification window for active
// MedSchedules and prunes expired notes.

class ZekraShell extends ConsumerStatefulWidget {
  /// Reminder uid passed in when the app was launched cold by tapping a
  /// notification. Routed to [DoseDueScreen] after the first frame.
  final String? coldTapPayload;

  const ZekraShell({super.key, this.coldTapPayload});

  @override
  ConsumerState<ZekraShell> createState() => _ZekraShellState();
}

class _ZekraShellState extends ConsumerState<ZekraShell>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runResumeTasks();
      final payload = widget.coldTapPayload;
      if (payload != null && payload.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DoseDueScreen(reminderUid: payload),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _runResumeTasks();
    }
  }

  Future<void> _runResumeTasks() async {
    final store = ref.read(zekraStoreProvider);
    final materializer = MedScheduleMaterializer(
      store,
      NotificationService.instance,
    );
    for (final schedule in store.listActiveSchedules()) {
      await materializer.materialize(schedule);
    }
    pruneExpiredNotes(store);
  }

  @override
  Widget build(BuildContext context) {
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
