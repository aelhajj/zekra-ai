import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../auth/inactivity_timer.dart';
import '../caregiver/activity_screen.dart';
import '../caregiver/care_plan_screen.dart';
import '../caregiver/caregiver_home_screen.dart';
import '../caregiver/patient_profile_screen.dart';
import '../caregiver/people_hub_screen.dart';
import '../caregiver/places_screen.dart';
import '../shared/theme.dart';

const _inactivityTimeout = Duration(minutes: 5);

// Caregiver-mode root. Four bottom-nav tabs: Home (overview), Care plan
// (reminders + events + meds), People (graph + photos + memories), Activity.
// AppBar carries the current tab's title, an overflow menu for Profile +
// Places, and a primary "Done" action that hands back to the patient.
// Auto-hands-back after 5 minutes idle (per docs/decisions.md 2026-04-26).

class CaregiverShell extends ConsumerStatefulWidget {
  const CaregiverShell({super.key});

  @override
  ConsumerState<CaregiverShell> createState() => _CaregiverShellState();
}

class _CaregiverShellState extends ConsumerState<CaregiverShell> {
  int _tab = 0;
  late final InactivityTimer _inactivity;

  static const _tabTitles = ['Home', 'Care plan', 'People', 'Activity'];

  @override
  void initState() {
    super.initState();
    _inactivity = InactivityTimer(
      timeout: _inactivityTimeout,
      onExpire: () {
        if (!mounted) return;
        ref.read(appModeProvider.notifier).returnToPatientMode();
      },
    );
    _inactivity.start();
  }

  @override
  void dispose() {
    _inactivity.dispose();
    super.dispose();
  }

  void _handBack() {
    ref.read(appModeProvider.notifier).returnToPatientMode();
  }

  void _openProfile() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PatientProfileScreen()),
    );
  }

  void _openPlaces() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PlacesScreen()),
    );
  }

  String _handBackLabel() {
    final profile = ref.watch(patientProfileProvider);
    final name = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : profile?.name ?? 'patient';
    return 'Done, hand back to $name';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(gradient: caregiverGradient),
      child: Listener(
      onPointerDown: (_) => _inactivity.bump(),
      onPointerMove: (_) => _inactivity.bump(),
      child: Scaffold(
        // Gradient wash is the actual background — Scaffold's surface is
        // transparent so the AppBar + bottom-nav float on top of it.
        backgroundColor: Colors.transparent,
        extendBody: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          elevation: 0,
          title: Text(_tabTitles[_tab]),
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: 'More',
              onSelected: (value) {
                switch (value) {
                  case 'profile':
                    _openProfile();
                  case 'places':
                    _openPlaces();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'profile',
                  child: ListTile(
                    leading: Icon(Icons.person_outline),
                    title: Text('Patient profile'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: 'places',
                  child: ListTile(
                    leading: Icon(Icons.place_outlined),
                    title: Text('Places'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: FilledButton.icon(
                onPressed: _handBack,
                icon: const Icon(Icons.logout, size: 18),
                label: Text(_handBackLabel()),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  textStyle: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
        body: Theme(
          // Every caregiver tab's inner Scaffold paints over the shell's
          // gradient with its own scaffoldBackgroundColor. Override to
          // transparent here so the mauve→cream wash shows on every tab.
          data: Theme.of(context).copyWith(
            scaffoldBackgroundColor: Colors.transparent,
            canvasColor: Colors.transparent,
          ),
          child: IndexedStack(
            index: _tab,
            children: [
              CaregiverHomeScreen(onJump: (i) => setState(() => _tab = i)),
              const CarePlanScreen(),
              const PeopleHubScreen(),
              const ActivityScreen(),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.assignment_outlined),
              selectedIcon: Icon(Icons.assignment),
              label: 'Care plan',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'People',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart),
              label: 'Activity',
            ),
          ],
        ),
      ),
    ),
  );
  }
}
