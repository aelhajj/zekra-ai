import 'package:flutter/material.dart';

import 'events_screen.dart';
import 'meds_screen.dart';
import 'reminders_screen.dart';

/// Care-plan hub: reminders, calendar events, and medication schedules
/// rolled into one screen with an inner TabBar. Replaces three separate
/// bottom-nav tabs in the caregiver shell — they're all variations on the
/// same "what does the patient need to do, and when" theme, and splitting
/// them inflated the nav past the 4-tab readability sweet spot.
class CarePlanScreen extends StatelessWidget {
  const CarePlanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Inner screens (Reminders / Events / Meds) each wrap their body in a
    // Scaffold, which paints over the caregiver-shell gradient. Override
    // their Scaffold background to transparent here so the mauve→cream
    // wash bleeds through the whole tab.
    final base = Theme.of(context);
    final transparent = base.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: Colors.transparent,
    );
    return Theme(
      data: transparent,
      child: DefaultTabController(
        length: 3,
        child: Column(
          children: const [
            _CarePlanTabBar(),
            Expanded(
              child: TabBarView(
                children: [
                  RemindersScreen(),
                  EventsScreen(),
                  MedsScreen(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CarePlanTabBar extends StatelessWidget {
  const _CarePlanTabBar();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: TabBar(
        labelColor: theme.colorScheme.primary,
        unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
        indicatorColor: theme.colorScheme.primary,
        tabs: const [
          Tab(icon: Icon(Icons.alarm_outlined), text: 'Reminders'),
          Tab(icon: Icon(Icons.event_outlined), text: 'Events'),
          Tab(icon: Icon(Icons.medication_outlined), text: 'Meds'),
        ],
      ),
    );
  }
}
