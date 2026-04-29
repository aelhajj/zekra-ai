import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../auth/inactivity_timer.dart';
import '../caregiver/manage_tab.dart';
import '../caregiver/patient_profile_screen.dart';
import '../caregiver/people_graph_screen.dart';
import '../caregiver/places_screen.dart';

const _inactivityTimeout = Duration(minutes: 5);

// Caregiver-mode root. Bottom-nav admin shell. AppBar carries the
// "Hand back to {patient}" action and a profile-edit icon. Body is wrapped in
// a Listener that bumps an InactivityTimer on every pointer event so the
// shell auto-hands-back after 5 minutes idle (per docs/decisions.md
// 2026-04-26).

class CaregiverShell extends ConsumerStatefulWidget {
  const CaregiverShell({super.key});

  @override
  ConsumerState<CaregiverShell> createState() => _CaregiverShellState();
}

class _CaregiverShellState extends ConsumerState<CaregiverShell> {
  int _tab = 0;
  late final InactivityTimer _inactivity;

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
      MaterialPageRoute<void>(
        builder: (_) => const PatientProfileScreen(),
      ),
    );
  }

  void _openPlaces() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const PlacesScreen(),
      ),
    );
  }

  // PROTOTYPE — Phase 7 graphview render check. Remove with the prototype file
  // once the real PeopleGraphScreen lands against ZekraStore.
  void _openPeopleGraphPrototype() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const PeopleGraphPrototypeScreen(),
      ),
    );
  }

  String _handBackLabel() {
    final profile = ref.watch(patientProfileProvider);
    final name = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : profile?.name ?? 'patient';
    return 'Hand back to $name';
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _inactivity.bump(),
      onPointerMove: (_) => _inactivity.bump(),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Caregiver'),
          actions: [
            IconButton(
              icon: const Icon(Icons.account_tree_outlined),
              tooltip: 'People graph (prototype)',
              onPressed: _openPeopleGraphPrototype,
            ),
            IconButton(
              icon: const Icon(Icons.place_outlined),
              tooltip: 'Places',
              onPressed: _openPlaces,
            ),
            IconButton(
              icon: const Icon(Icons.person_outline),
              tooltip: 'Patient profile',
              onPressed: _openProfile,
            ),
            TextButton.icon(
              onPressed: _handBack,
              icon: const Icon(Icons.logout),
              label: Text(_handBackLabel()),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: IndexedStack(
            index: _tab,
            children: const [
              _PeopleTab(),
              _PlaceholderTab(label: 'Memories', phase: 7),
              _PlaceholderTab(label: 'Reminders', phase: 8),
              _PlaceholderTab(label: 'Meds', phase: 7),
              _PlaceholderTab(label: 'Activity', phase: 7),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              label: 'People',
            ),
            NavigationDestination(
              icon: Icon(Icons.favorite_outline),
              label: 'Memories',
            ),
            NavigationDestination(
              icon: Icon(Icons.alarm_outlined),
              label: 'Reminders',
            ),
            NavigationDestination(
              icon: Icon(Icons.medication_outlined),
              label: 'Meds',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              label: 'Activity',
            ),
          ],
        ),
      ),
    );
  }
}

class _PeopleTab extends StatelessWidget {
  const _PeopleTab();

  @override
  Widget build(BuildContext context) {
    // ManageTab is the existing photo-ingest + clustering FSM. Phase 7 will
    // split this into separate "People" and "Photos" sub-screens; for now,
    // the People tab opens directly into the ingest workflow.
    return const ManageTab();
  }
}

class _PlaceholderTab extends StatelessWidget {
  final String label;
  final int phase;

  const _PlaceholderTab({required this.label, required this.phase});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.construction,
                size: 64, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(label, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text('Coming in Phase $phase',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                )),
          ],
        ),
      ),
    );
  }
}
