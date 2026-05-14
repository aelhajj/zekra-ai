import 'package:flutter/material.dart';

import 'people_cards_screen.dart';
import 'people_graph_screen.dart';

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
    _controller.addListener(() => setState(() {}));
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
          // Cross-fade between the two inner views. AnimatedSwitcher with a
          // FadeTransition reads as smoother than TabBarView's default slide
          // — the slide drags the kinship card grid awkwardly across the
          // family-tree canvas mid-transition.
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 320),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              final fade = FadeTransition(opacity: animation, child: child);
              final slide = Tween<Offset>(
                begin: const Offset(0, 0.02),
                end: Offset.zero,
              ).animate(animation);
              return SlideTransition(position: slide, child: fade);
            },
            child: _controller.index == 0
                ? const PeopleCardsScreen(key: ValueKey('cards'))
                : const PeopleGraphScreen(
                    key: ValueKey('graph'),
                    embedded: true,
                  ),
          ),
        ),
      ],
    );
  }
}
