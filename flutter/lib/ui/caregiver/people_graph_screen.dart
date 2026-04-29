// PROTOTYPE — Phase 7 People graph render check.
//
// Hardcoded fake family. No ObjectBox. The goal is to verify that
// `graphview` renders composite spouse-pair nodes correctly with parent
// edges anchored at the midpoint of the pair, before we wire the real
// PersonEntity / RelationshipEntity store + traversal in.
//
// Discard this file when the real PeopleGraphScreen lands.

import 'package:flutter/material.dart';
import 'package:graphview/GraphView.dart';

class PeopleGraphPrototypeScreen extends StatefulWidget {
  const PeopleGraphPrototypeScreen({super.key});

  @override
  State<PeopleGraphPrototypeScreen> createState() =>
      _PeopleGraphPrototypeScreenState();
}

class _PeopleGraphPrototypeScreenState
    extends State<PeopleGraphPrototypeScreen> {
  late final _Family family;
  late final Graph graph;
  late final BuchheimWalkerConfiguration config;
  late final Map<String, _Unit> unitById;

  @override
  void initState() {
    super.initState();
    family = _seedFamily();
    final built = _buildGraph(family);
    graph = built.graph;
    unitById = built.unitById;
    config = BuchheimWalkerConfiguration()
      ..siblingSeparation = 32
      ..levelSeparation = 64
      ..subtreeSeparation = 48
      ..orientation = BuchheimWalkerConfiguration.ORIENTATION_TOP_BOTTOM;
  }

  @override
  Widget build(BuildContext context) {
    final standalone = family.people.values
        .where((p) => !family.isInTree(p.id) && !p.isSelf)
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('People graph (prototype)')),
      body: SafeArea(
        top: false,
        child: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              constrained: false,
              boundaryMargin: const EdgeInsets.all(400),
              minScale: 0.3,
              maxScale: 2.5,
              child: Padding(
                padding: const EdgeInsets.all(48),
                child: GraphView(
                  graph: graph,
                  algorithm: BuchheimWalkerAlgorithm(
                    config,
                    TreeEdgeRenderer(config),
                  ),
                  builder: (node) {
                    final unit = unitById[node.key!.value as String]!;
                    return _UnitWidget(
                      unit: unit,
                      onTapPerson: _showPersonSheet,
                    );
                  },
                ),
              ),
            ),
          ),
          if (standalone.isNotEmpty)
            _SocialCluster(
              people: standalone,
              onTapPerson: _showPersonSheet,
            ),
        ],
        ),
      ),
    );
  }

  void _showPersonSheet(_Person person) {
    showDialog<void>(
      context: context,
      builder: (_) => _PersonDialog(person: person, family: family),
    );
  }
}

// ─── Composite-node algorithm ────────────────────────────────────────────────
//
// Walk spouse edges → group people into _Unit (singleton or pair).
// For every parent edge, find the unit containing the parent and the unit
// containing the child; emit one graphview edge per (parent_unit, child_unit)
// pair, dedup'd. Children render below the composite midpoint automatically
// because the layout engine measures the rendered widget's actual width.

class _BuiltGraph {
  final Graph graph;
  final Map<String, _Unit> unitById;
  _BuiltGraph(this.graph, this.unitById);
}

_BuiltGraph _buildGraph(_Family family) {
  final unitOfPerson = <String, _Unit>{};
  final unitById = <String, _Unit>{};

  for (final spouse in family.spouseEdges) {
    final a = family.people[spouse.a]!;
    final b = family.people[spouse.b]!;
    final unit = _Unit.couple(a, b);
    unitOfPerson[a.id] = unit;
    unitOfPerson[b.id] = unit;
    unitById[unit.id] = unit;
  }

  for (final person in family.people.values) {
    if (unitOfPerson.containsKey(person.id)) continue;
    if (!family.isInTree(person.id)) continue;
    final unit = _Unit.single(person);
    unitOfPerson[person.id] = unit;
    unitById[unit.id] = unit;
  }

  final graph = Graph();
  for (final unit in unitById.values) {
    graph.addNode(Node.Id(unit.id));
  }

  final emitted = <String>{};
  for (final edge in family.parentEdges) {
    final parentUnit = unitOfPerson[edge.parent];
    final childUnit = unitOfPerson[edge.child];
    if (parentUnit == null || childUnit == null) continue;
    final key = '${parentUnit.id}->${childUnit.id}';
    if (emitted.contains(key)) continue;
    emitted.add(key);
    graph.addEdge(Node.Id(parentUnit.id), Node.Id(childUnit.id));
  }

  return _BuiltGraph(graph, unitById);
}

// ─── Unit + widget ───────────────────────────────────────────────────────────

class _Unit {
  final String id;
  final _Person primary;
  final _Person? spouse;

  _Unit.single(this.primary)
      : spouse = null,
        id = 'person:${primary.id}';

  _Unit.couple(this.primary, _Person spouseOf)
      : spouse = spouseOf,
        // Order ids so couple(A, B) and couple(B, A) collapse to one unit.
        id = 'couple:${[primary.id, spouseOf.id]..sort()}'.replaceAll(
          RegExp(r'[\[\]\s]'),
          '',
        );
}

class _UnitWidget extends StatelessWidget {
  final _Unit unit;
  final void Function(_Person) onTapPerson;

  const _UnitWidget({required this.unit, required this.onTapPerson});

  @override
  Widget build(BuildContext context) {
    if (unit.spouse == null) {
      return _PersonCard(person: unit.primary, onTap: () => onTapPerson(unit.primary));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _PersonCard(person: unit.primary, onTap: () => onTapPerson(unit.primary)),
        const _SpouseConnector(),
        _PersonCard(person: unit.spouse!, onTap: () => onTapPerson(unit.spouse!)),
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  final _Person person;
  final VoidCallback onTap;

  const _PersonCard({required this.person, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSelf = person.isSelf;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 104,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: isSelf
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelf
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
            width: isSelf ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              child: Text(person.initials, style: theme.textTheme.bodyMedium),
            ),
            const SizedBox(height: 4),
            Text(
              person.name,
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              isSelf ? 'You' : person.relation,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _SpouseConnector extends StatelessWidget {
  const _SpouseConnector();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 28,
      height: 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 2,
            color: theme.colorScheme.outline,
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            color: theme.scaffoldBackgroundColor,
            child: Icon(
              Icons.favorite,
              size: 14,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SocialCluster extends StatelessWidget {
  final List<_Person> people;
  final void Function(_Person) onTapPerson;

  const _SocialCluster({required this.people, required this.onTapPerson});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Social', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 110,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: people.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _PersonCard(
                person: people[i],
                onTap: () => onTapPerson(people[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonDialog extends StatelessWidget {
  final _Person person;
  final _Family family;

  const _PersonDialog({required this.person, required this.family});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final relations = family.atomicRelationsOf(person.id).toList();

    return AlertDialog(
      title: Text(person.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            person.isSelf ? 'Patient' : person.relation,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Text('Atomic relations (debug)', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          if (relations.isEmpty)
            Text('— none —', style: theme.textTheme.bodySmall)
          else
            ...relations.map(
              (s) => Text('• $s', style: theme.textTheme.bodySmall),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton.tonal(
          onPressed: () => Navigator.pop(context),
          child: const Text('Add relative'),
        ),
      ],
    );
  }
}

// ─── Hardcoded family (prototype) ────────────────────────────────────────────

class _Person {
  final String id;
  final String name;
  final String relation; // human label only, not used for traversal in v1
  final bool isSelf;
  _Person(this.id, this.name, this.relation, {this.isSelf = false});
  String get initials => name.split(' ').take(2).map((p) => p[0]).join();
}

class _ParentEdge {
  final String parent;
  final String child;
  _ParentEdge(this.parent, this.child);
}

class _SpouseEdge {
  final String a;
  final String b;
  _SpouseEdge(this.a, this.b);
}

class _Family {
  final Map<String, _Person> people;
  final List<_ParentEdge> parentEdges;
  final List<_SpouseEdge> spouseEdges;

  _Family({
    required this.people,
    required this.parentEdges,
    required this.spouseEdges,
  });

  // A person is "in the kinship tree" if they have any parent or spouse edge,
  // OR they're SELF. Standalone non-kin (doctor) render in the Social cluster.
  bool isInTree(String id) {
    if (people[id]?.isSelf == true) return true;
    final hasParent = parentEdges.any((e) => e.parent == id || e.child == id);
    final hasSpouse = spouseEdges.any((e) => e.a == id || e.b == id);
    return hasParent || hasSpouse;
  }

  Iterable<String> atomicRelationsOf(String id) sync* {
    for (final e in parentEdges.where((e) => e.parent == id)) {
      yield 'parent of ${people[e.child]?.name ?? e.child}';
    }
    for (final e in parentEdges.where((e) => e.child == id)) {
      yield 'child of ${people[e.parent]?.name ?? e.parent}';
    }
    for (final e in spouseEdges) {
      if (e.a == id) yield 'spouse of ${people[e.b]?.name ?? e.b}';
      if (e.b == id) yield 'spouse of ${people[e.a]?.name ?? e.a}';
    }
  }
}

_Family _seedFamily() {
  final people = <String, _Person>{
    'self': _Person('self', 'Amina', 'Patient', isSelf: true),
    'omar': _Person('omar', 'Omar', 'spouse'),
    'sarah': _Person('sarah', 'Sarah', 'daughter'),
    'mike': _Person('mike', 'Mike', 'son-in-law'),
    'ahmad': _Person('ahmad', 'Ahmad', 'grandson'),
    'layla': _Person('layla', 'Layla', 'granddaughter'),
    'tariq': _Person('tariq', 'Tariq', 'son'),
    'nour': _Person('nour', 'Nour', 'granddaughter'),
    'doctor': _Person('doctor', 'Dr. Samir', 'doctor'),
  };
  final parentEdges = <_ParentEdge>[
    _ParentEdge('self', 'sarah'),
    _ParentEdge('omar', 'sarah'),
    _ParentEdge('self', 'tariq'),
    _ParentEdge('omar', 'tariq'),
    _ParentEdge('sarah', 'ahmad'),
    _ParentEdge('mike', 'ahmad'),
    _ParentEdge('sarah', 'layla'),
    _ParentEdge('mike', 'layla'),
    _ParentEdge('tariq', 'nour'),
  ];
  final spouseEdges = <_SpouseEdge>[
    _SpouseEdge('self', 'omar'),
    _SpouseEdge('sarah', 'mike'),
  ];
  return _Family(
    people: people,
    parentEdges: parentEdges,
    spouseEdges: spouseEdges,
  );
}
