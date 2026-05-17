import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../data/zekra_store.dart';
import '../../memory/recall.dart';
import '../../memory/reminder_lifecycle.dart';
import '../../services/med_schedule_materializer.dart';
import '../patient/dose_due_screen.dart';
import 'caregiver_shell.dart';
import 'mode_transition.dart';
import 'onboarding_flow.dart';
import 'patient_shell.dart';

// Root of the dual-mode app. Watches AppMode and swaps between onboarding,
// patient, and caregiver shells with a visible cross-fade. The active theme
// (patient green vs caregiver slate) is set on MaterialApp in main.dart so
// pushed routes and dialogs in the root overlay inherit the right palette.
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
  /// Periodic in-app prune so a long foreground session doesn't accumulate
  /// stale `object` notes (24h expiry) or finished reminders between the
  /// resume-time sweeps. Cadence is coarse — note decay thresholds are in
  /// hours/days, not seconds, so a 15-min tick is plenty.
  static const _pruneInterval = Duration(minutes: 15);
  Timer? _pruneTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runMaintenance();
      final payload = widget.coldTapPayload;
      if (payload != null && payload.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DoseDueScreen(reminderUid: payload),
          ),
        );
      }
    });
    _pruneTimer = Timer.periodic(_pruneInterval, (_) => _runPruneSweep());
  }

  @override
  void dispose() {
    _pruneTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _runMaintenance();
    }
  }

  /// Resume-time maintenance — top up the 14-day notification window for
  /// active MedSchedules (only needed when waking from background), then
  /// run the prune sweep shared with the periodic timer. Materialize only
  /// the deduped survivors; cancel + delete reminders that any duplicate
  /// schedule already queued so the patient stops getting 5x notifications
  /// at 09:00 for one dose.
  Future<void> _runMaintenance() async {
    final store = ref.read(zekraStoreProvider);
    final materializer = ref.read(medScheduleMaterializerProvider);
    final partition = store.partitionActiveSchedulesByDedup();
    for (final duplicate in partition.dropped) {
      await materializer.cancelAndDeleteFor(duplicate.uid);
    }
    for (final schedule in partition.kept) {
      final result = await materializer.materialize(schedule);
      if (!result.success) {
        debugPrint(
          '[medMaterializer] resume topup for ${schedule.medication}: '
          '${result.summary()}',
        );
      }
    }
    _runPruneSweep();
  }

  /// Shared by resume + the periodic in-app timer. Two-pass note prune:
  /// explicit eventExpires first (event-category notes), then category-
  /// driven stale sweep (object after 24h, routine after 7d). Then reap
  /// finished reminders so today_summary doesn't carry leftovers forward.
  void _runPruneSweep() {
    if (!mounted) return;
    final store = ref.read(zekraStoreProvider);
    pruneExpiredNotes(store);
    pruneStaleNotes(store);
    pruneFinishedReminders(store);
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
          AppMode.caregiver => const CaregiverShell(),
        },
      ),
    );
  }
}
