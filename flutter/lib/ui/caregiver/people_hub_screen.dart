import 'package:flutter/material.dart';

import 'people_cards_screen.dart';
import 'people_constellation_screen.dart';

/// People hub: two inner tabs only.
///
///   People — card grid of everyone in the patient's life, with primary
///            affordances (add photos, all memories) inline. Photo ingest
///            and memory management are launched from here as full-screen
///            routes rather than crowding the hub with their own tabs.
///   Family view — kinship graph rendered from [PeopleGraphScreen].
///
/// Earlier this screen had three inner tabs (Graph, Photos, Memories); the
/// caregiver thinks in terms of people, not piles of data, so we collapsed
/// them.
class PeopleHubScreen extends StatefulWidget {
  const PeopleHubScreen({super.key});

  @override
  State<PeopleHubScreen> createState() => _PeopleHubScreenState();
}

class _PeopleHubScreenState extends State<PeopleHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Material(
          color: Colors.transparent,
          child: TabBar(
            controller: _controller,
            labelColor: theme.colorScheme.primary,
            unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
            indicatorColor: theme.colorScheme.primary,
            tabs: const [
              Tab(icon: Icon(Icons.people_alt_outlined), text: 'People'),
              Tab(icon: Icon(Icons.account_tree_outlined), text: 'Family view'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _controller,
            children: const [
              PeopleCardsScreen(),
              PeopleConstellationScreen(),
            ],
          ),
        ),
      ],
    );
  }
}
