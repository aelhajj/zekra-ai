import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:graphview/GraphView.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/relations.dart';

/// Caregiver-shell People tab. Loads `PersonEntity` + `RelationshipEntity`
/// from `ZekraStore` into a `RelationGraphSnapshot`, collapses spouse pairs
/// into composite render units, and lays the kinship subtree out via
/// `graphview`'s Buchheim-Walker algorithm centered on SELF. Non-kin (doctor,
/// friend, neighbor, caregiver) render in a separate Social cluster strip.
///
/// See docs/decisions.md § 2026-04-27 for the rendering algorithm and the
/// MVP happy-path scope (no remarriage, no half/step distinctions).
class PeopleGraphScreen extends ConsumerStatefulWidget {
  const PeopleGraphScreen({super.key});

  @override
  ConsumerState<PeopleGraphScreen> createState() => _PeopleGraphScreenState();
}

class _PeopleGraphScreenState extends ConsumerState<PeopleGraphScreen> {
  late final BuchheimWalkerConfiguration _config;

  @override
  void initState() {
    super.initState();
    // Card height is ~104 px and includes a name + relation label; tighter
    // levelSeparation causes adjacent generations to visually collide.
    _config = BuchheimWalkerConfiguration()
      ..siblingSeparation = 48
      ..levelSeparation = 120
      ..subtreeSeparation = 64
      ..orientation = BuchheimWalkerConfiguration.ORIENTATION_TOP_BOTTOM;
  }

  @override
  Widget build(BuildContext context) {
    final asyncSnapshot = ref.watch(relationGraphSnapshotProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('People')),
      body: SafeArea(
        top: false,
        child: asyncSnapshot.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Failed to load People: $e')),
          data: (snapshot) => snapshot.selfUid == null
              ? const _NoSelfState()
              : _GraphBody(
                  snapshot: snapshot,
                  config: _config,
                  onTapPerson: _showPersonSheet,
                ),
        ),
      ),
    );
  }

  Future<void> _showPersonSheet(PersonEntity person) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PersonSheet(person: person),
    );
    // No setState needed: relationGraphSnapshotProvider is reactive and any
    // writes inside the dialog flow trigger a rebuild automatically.
  }
}

// ─── Empty / no-SELF state ───────────────────────────────────────────────────

class _NoSelfState extends StatelessWidget {
  const _NoSelfState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.person_outline,
              size: 64,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              "Patient profile isn't set up yet.",
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Open the patient profile from the AppBar to finish onboarding.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Graph body ──────────────────────────────────────────────────────────────

class _GraphBody extends StatelessWidget {
  final RelationGraphSnapshot snapshot;
  final BuchheimWalkerConfiguration config;
  final void Function(PersonEntity) onTapPerson;

  const _GraphBody({
    required this.snapshot,
    required this.config,
    required this.onTapPerson,
  });

  @override
  Widget build(BuildContext context) {
    final built = _buildGraph(snapshot);
    final standalone = snapshot.peopleByUid.values
        .where((p) => !built.unitByPersonUid.containsKey(p.uid) && !p.isSelf)
        .toList();

    return Column(
      children: [
        Expanded(
          child: built.unitById.length <= 1 && standalone.isEmpty
              ? _SoloSelfCard(
                  self: snapshot.peopleByUid[snapshot.selfUid!]!,
                  onTap: onTapPerson,
                )
              : InteractiveViewer(
                  constrained: false,
                  boundaryMargin: const EdgeInsets.all(400),
                  minScale: 0.3,
                  maxScale: 2.5,
                  child: Padding(
                    padding: const EdgeInsets.all(48),
                    child: GraphView(
                      graph: built.graph,
                      algorithm: BuchheimWalkerAlgorithm(
                        config,
                        TreeEdgeRenderer(config),
                      ),
                      builder: (node) {
                        final unit = built.unitById[node.key!.value as String]!;
                        return _UnitWidget(
                          unit: unit,
                          snapshot: snapshot,
                          onTapPerson: onTapPerson,
                        );
                      },
                    ),
                  ),
                ),
        ),
        if (standalone.isNotEmpty)
          _SocialCluster(
            people: standalone,
            snapshot: snapshot,
            onTapPerson: onTapPerson,
          ),
      ],
    );
  }
}

// ─── Composite-node pre-pass ─────────────────────────────────────────────────
//
// Spouse edges are an undirected lateral relation that breaks Buchheim-Walker's
// strict tree assumption. Pre-pass collapses each married pair into one render
// unit so the layout sees a clean tree of units. See docs/decisions.md
// § 2026-04-27 § Rendering.

class _BuiltGraph {
  final Graph graph;
  final Map<String, _Unit> unitById;
  final Map<String, _Unit> unitByPersonUid;
  _BuiltGraph(this.graph, this.unitById, this.unitByPersonUid);
}

_BuiltGraph _buildGraph(RelationGraphSnapshot snapshot) {
  final unitByPersonUid = <String, _Unit>{};
  final unitById = <String, _Unit>{};

  // Index spouse edges. MVP happy-path: each person has at most one spouse
  // (debug-asserted in `ZekraStore.writeRelationship`).
  final spousePairs = <String, String>{};
  for (final edge in snapshot.relationships) {
    if (edge.relationType != RelationType.spouse) continue;
    final fromUid = edge.fromPerson.target?.uid;
    final toUid = edge.toPerson.target?.uid;
    if (fromUid == null || toUid == null) continue;
    spousePairs[fromUid] = toUid;
  }

  // Build couple units first so we don't double-add either partner.
  for (final entry in spousePairs.entries) {
    if (unitByPersonUid.containsKey(entry.key)) continue;
    final a = snapshot.peopleByUid[entry.key];
    final b = snapshot.peopleByUid[entry.value];
    if (a == null || b == null) continue;
    final unit = _Unit.couple(a, b);
    unitByPersonUid[a.uid] = unit;
    unitByPersonUid[b.uid] = unit;
    unitById[unit.id] = unit;
  }

  // Singleton units for everyone in the kinship tree (SELF, anyone in a
  // couple, or anyone touching a parent/sibling edge). Sibling edges are
  // eagerly closed at write time, so a sibling endpoint reachable from SELF
  // implies kinship.
  bool isInKinTree(PersonEntity p) {
    if (p.isSelf) return true;
    if (unitByPersonUid.containsKey(p.uid)) return true;
    for (final edge in snapshot.relationships) {
      final type = edge.relationType;
      if (type != RelationType.parent && type != RelationType.sibling) continue;
      final fromUid = edge.fromPerson.target?.uid;
      final toUid = edge.toPerson.target?.uid;
      if (fromUid == p.uid || toUid == p.uid) return true;
    }
    return false;
  }

  for (final person in snapshot.peopleByUid.values) {
    if (unitByPersonUid.containsKey(person.uid)) continue;
    if (!isInKinTree(person)) continue;
    final unit = _Unit.single(person);
    unitByPersonUid[person.uid] = unit;
    unitById[unit.id] = unit;
  }

  final graph = Graph();
  for (final unit in unitById.values) {
    graph.addNode(Node.Id(unit.id));
  }

  // Parent edges (stored + sibling-derived). A sibling shares parents with
  // their siblings, so for layout we treat parent(P, X) as also implying
  // parent(P, Y) for every Y in X's sibling group. Pure layout inference —
  // not written back to the store. Siblings stay at the same tree level
  // hanging off their shared parent unit.
  final parentChildPairs = <(String, String)>{};
  for (final edge in snapshot.relationships) {
    if (edge.relationType != RelationType.parent) continue;
    final parentUid = edge.fromPerson.target?.uid;
    final childUid = edge.toPerson.target?.uid;
    if (parentUid == null || childUid == null) continue;
    parentChildPairs.add((parentUid, childUid));
  }
  final siblingsByPersonUid = <String, Set<String>>{};
  for (final edge in snapshot.relationships) {
    if (edge.relationType != RelationType.sibling) continue;
    final fromUid = edge.fromPerson.target?.uid;
    final toUid = edge.toPerson.target?.uid;
    if (fromUid == null || toUid == null) continue;
    siblingsByPersonUid.putIfAbsent(fromUid, () => {}).add(toUid);
  }
  for (final (parentUid, childUid) in [...parentChildPairs]) {
    for (final siblingUid in siblingsByPersonUid[childUid] ?? const <String>{}) {
      parentChildPairs.add((parentUid, siblingUid));
    }
  }

  // Collapse to unit-to-unit edges, deduped (a child of two parents in one
  // couple unit produces one edge from the couple to the child).
  final emitted = <String>{};
  for (final (parentUid, childUid) in parentChildPairs) {
    final parentUnit = unitByPersonUid[parentUid];
    final childUnit = unitByPersonUid[childUid];
    if (parentUnit == null || childUnit == null) continue;
    if (parentUnit.id == childUnit.id) continue;
    final key = '${parentUnit.id}->${childUnit.id}';
    if (emitted.contains(key)) continue;
    emitted.add(key);
    graph.addEdge(Node.Id(parentUnit.id), Node.Id(childUnit.id));
  }

  return _BuiltGraph(graph, unitById, unitByPersonUid);
}

class _Unit {
  final String id;
  final PersonEntity primary;
  final PersonEntity? spouse;

  _Unit.single(this.primary)
      : spouse = null,
        id = 'person:${primary.uid}';

  _Unit.couple(this.primary, PersonEntity spouseOf)
      : spouse = spouseOf,
        // Order uids so couple(A, B) and couple(B, A) collapse to one unit.
        id = 'couple:${[primary.uid, spouseOf.uid]..sort()}'.replaceAll(
          RegExp(r'[\[\]\s]'),
          '',
        );
}

// ─── Render widgets ──────────────────────────────────────────────────────────

class _UnitWidget extends StatelessWidget {
  final _Unit unit;
  final RelationGraphSnapshot snapshot;
  final void Function(PersonEntity) onTapPerson;

  const _UnitWidget({
    required this.unit,
    required this.snapshot,
    required this.onTapPerson,
  });

  @override
  Widget build(BuildContext context) {
    if (unit.spouse == null) {
      return _PersonCard(
        person: unit.primary,
        snapshot: snapshot,
        onTap: () => onTapPerson(unit.primary),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _PersonCard(
          person: unit.primary,
          snapshot: snapshot,
          onTap: () => onTapPerson(unit.primary),
        ),
        const _SpouseConnector(),
        _PersonCard(
          person: unit.spouse!,
          snapshot: snapshot,
          onTap: () => onTapPerson(unit.spouse!),
        ),
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  final PersonEntity person;
  final RelationGraphSnapshot snapshot;
  final VoidCallback onTap;

  const _PersonCard({
    required this.person,
    required this.snapshot,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSelf = person.isSelf;
    final relation = describeRelationToSelf(person.uid, snapshot);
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
              child: Text(_initials(person.name), style: theme.textTheme.bodyMedium),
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
              isSelf ? 'You' : relation,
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
          Container(height: 2, color: theme.colorScheme.outline),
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

class _SoloSelfCard extends StatelessWidget {
  final PersonEntity self;
  final void Function(PersonEntity) onTap;

  const _SoloSelfCard({required this.self, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: () => onTap(self),
              child: Container(
                width: 140,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.colorScheme.primary, width: 2),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: theme.colorScheme.surfaceContainerHighest,
                      child: Text(
                        _initials(self.name),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(self.name, style: theme.textTheme.titleSmall),
                    Text(
                      'You',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              "Tap your card to add your first relative.",
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _SocialCluster extends StatelessWidget {
  final List<PersonEntity> people;
  final RelationGraphSnapshot snapshot;
  final void Function(PersonEntity) onTapPerson;

  const _SocialCluster({
    required this.people,
    required this.snapshot,
    required this.onTapPerson,
  });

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
                snapshot: snapshot,
                onTap: () => onTapPerson(people[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  return parts.take(2).map((p) => p[0].toUpperCase()).join();
}

// ─── PersonSheet (tap-to-edit) ───────────────────────────────────────────────

class _PersonSheet extends ConsumerWidget {
  final PersonEntity person;

  const _PersonSheet({required this.person});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watch the reactive snapshot so the dialog reflects writes made via
    // _AddRelativeSheet (which pops back to here) without manual setState.
    // Falls back to a one-shot read while the stream's first frame settles.
    final snapshot = ref.watch(relationGraphSnapshotProvider).maybeWhen(
          data: (s) => s,
          orElse: () => ref.read(zekraStoreProvider).relationGraphSnapshot(),
        );
    final relation = describeRelationToSelf(person.uid, snapshot);
    final atomicEdges = _atomicEdgeLabels(person, snapshot);

    return AlertDialog(
      title: Text(person.name),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              person.isSelf ? 'You (the patient)' : relation,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
            ),
            if (atomicEdges.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Relationships',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              ...atomicEdges.map(
                (label) => Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('• $label'),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!person.isSelf)
          TextButton(
            onPressed: () => _confirmDelete(context, ref),
            child: Text(
              'Delete',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.pop(context);
            await showDialog<void>(
              context: context,
              builder: (_) => _AddRelativeSheet(anchor: person),
            );
          },
          child: const Text('Add relative'),
        ),
      ],
    );
  }

  List<String> _atomicEdgeLabels(PersonEntity person, RelationGraphSnapshot g) {
    final labels = <String>[];
    for (final edge in g.relationships) {
      final fromUid = edge.fromPerson.target?.uid;
      final toUid = edge.toPerson.target?.uid;
      if (fromUid == null || toUid == null) continue;
      if (fromUid != person.uid && toUid != person.uid) continue;

      final type = edge.relationType;
      if (type == RelationType.parent) {
        if (fromUid == person.uid) {
          labels.add('parent of ${g.peopleByUid[toUid]?.name ?? toUid}');
        } else {
          labels.add('child of ${g.peopleByUid[fromUid]?.name ?? fromUid}');
        }
      } else if (RelationType.symmetric.contains(type)) {
        // Two stored rows for symmetric edges; only emit the outgoing one
        // so the list doesn't show "spouse of X" twice.
        if (fromUid != person.uid) continue;
        labels.add('$type of ${g.peopleByUid[toUid]?.name ?? toUid}');
      } else {
        // Non-kin: outgoing direction (from SELF to person) — show the tag.
        final otherUid = fromUid == person.uid ? toUid : fromUid;
        labels.add('$type — ${g.peopleByUid[otherUid]?.name ?? otherUid}');
      }
    }
    return labels;
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove person?'),
        content: Text(
          'Remove ${person.name} from the People graph? Their memories and '
          'photos stay; only the kinship/relationship edges are removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    ref.read(zekraStoreProvider).deletePerson(person.uid);
    if (context.mounted) Navigator.pop(context);
  }
}

// ─── AddRelativeSheet ────────────────────────────────────────────────────────
//
// Step 1: pick a relation type (4 kin + 4 non-kin buttons).
// Step 2: search & pick existing Person, or inline-create a new one.
// Confirm: writes via [ZekraStore.writeRelationship] (transactional, dedup'd,
// inverse-paired for symmetric types). The "Child" button writes
// `parent(anchor, newPerson)` — UI label only; store call uses canonical
// types.

class _AddRelativeSheet extends ConsumerStatefulWidget {
  final PersonEntity anchor;
  const _AddRelativeSheet({required this.anchor});

  @override
  ConsumerState<_AddRelativeSheet> createState() => _AddRelativeSheetState();
}

/// UI labels are role-from-anchor's-perspective; the canonical write direction
/// is fixed regardless of which button the caregiver tapped.
enum _RelativeRole { parent, spouse, child, sibling, doctor, friend, neighbor, caregiver }

extension on _RelativeRole {
  String get label => switch (this) {
        _RelativeRole.parent => 'Parent',
        _RelativeRole.spouse => 'Spouse',
        _RelativeRole.child => 'Child',
        _RelativeRole.sibling => 'Sibling',
        _RelativeRole.doctor => 'Doctor',
        _RelativeRole.friend => 'Friend',
        _RelativeRole.neighbor => 'Neighbor',
        _RelativeRole.caregiver => 'Caregiver',
      };

  IconData get icon => switch (this) {
        _RelativeRole.parent => Icons.escalator_warning_outlined,
        _RelativeRole.spouse => Icons.favorite_outline,
        _RelativeRole.child => Icons.child_care_outlined,
        _RelativeRole.sibling => Icons.people_outline,
        _RelativeRole.doctor => Icons.medical_services_outlined,
        _RelativeRole.friend => Icons.emoji_people_outlined,
        _RelativeRole.neighbor => Icons.house_outlined,
        _RelativeRole.caregiver => Icons.volunteer_activism_outlined,
      };
}

class _AddRelativeSheetState extends ConsumerState<_AddRelativeSheet> {
  _RelativeRole? _role;
  final _searchController = TextEditingController();
  final _newNameController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    _newNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_role == null) {
      return AlertDialog(
        title: Text('Add relative for ${widget.anchor.name}'),
        content: SizedBox(
          width: 360,
          child: _RoleGrid(onPick: (r) => setState(() => _role = r)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      );
    }
    return _PickPersonDialog(
      role: _role!,
      anchor: widget.anchor,
      searchController: _searchController,
      newNameController: _newNameController,
      onBack: () => setState(() => _role = null),
      onSubmit: _submit,
    );
  }

  Future<void> _submit({PersonEntity? existing, String? newName}) async {
    final store = ref.read(zekraStoreProvider);
    PersonEntity relative;
    if (existing != null) {
      relative = existing;
    } else {
      final name = (newName ?? '').trim();
      if (name.isEmpty) return;
      const uuid = Uuid();
      relative = PersonEntity(
        uid: 'p_${uuid.v4().substring(0, 12)}',
        name: name,
      );
      store.putPerson(relative);
    }

    final (fromUid, toUid, type) = _canonicalize(widget.anchor, relative, _role!);
    store.writeRelationship(fromUid, toUid, type);
    if (mounted) Navigator.pop(context);
  }

  /// Translate a UI role chosen relative to [anchor] into the canonical
  /// `(fromUid, toUid, RelationType)` tuple stored on disk.
  (String fromUid, String toUid, String type) _canonicalize(
    PersonEntity anchor,
    PersonEntity relative,
    _RelativeRole role,
  ) {
    switch (role) {
      case _RelativeRole.parent:
        return (relative.uid, anchor.uid, RelationType.parent);
      case _RelativeRole.child:
        return (anchor.uid, relative.uid, RelationType.parent);
      case _RelativeRole.spouse:
        return (anchor.uid, relative.uid, RelationType.spouse);
      case _RelativeRole.sibling:
        return (anchor.uid, relative.uid, RelationType.sibling);
      case _RelativeRole.doctor:
        return (anchor.uid, relative.uid, RelationType.doctor);
      case _RelativeRole.friend:
        return (anchor.uid, relative.uid, RelationType.friend);
      case _RelativeRole.neighbor:
        return (anchor.uid, relative.uid, RelationType.neighbor);
      case _RelativeRole.caregiver:
        return (anchor.uid, relative.uid, RelationType.caregiver);
    }
  }
}

class _RoleGrid extends StatelessWidget {
  final void Function(_RelativeRole) onPick;
  const _RoleGrid({required this.onPick});

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      shrinkWrap: true,
      crossAxisCount: 2,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 2.4,
      children: [
        for (final role in _RelativeRole.values)
          OutlinedButton.icon(
            onPressed: () => onPick(role),
            icon: Icon(role.icon, size: 22),
            label: Text(role.label),
          ),
      ],
    );
  }
}

class _PickPersonDialog extends ConsumerStatefulWidget {
  final _RelativeRole role;
  final PersonEntity anchor;
  final TextEditingController searchController;
  final TextEditingController newNameController;
  final VoidCallback onBack;
  final Future<void> Function({PersonEntity? existing, String? newName}) onSubmit;

  const _PickPersonDialog({
    required this.role,
    required this.anchor,
    required this.searchController,
    required this.newNameController,
    required this.onBack,
    required this.onSubmit,
  });

  @override
  ConsumerState<_PickPersonDialog> createState() => _PickPersonDialogState();
}

class _PickPersonDialogState extends ConsumerState<_PickPersonDialog> {
  // 'existing' | 'new'
  String _mode = 'existing';

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(zekraStoreProvider);
    final query = widget.searchController.text.trim();
    final matches = query.isEmpty
        ? <PersonEntity>[]
        : store
            .findPeopleByName(query)
            .where((p) => p.uid != widget.anchor.uid)
            .toList();

    return AlertDialog(
      title: Text('${widget.role.label} for ${widget.anchor.name}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'existing', label: Text('Existing')),
                ButtonSegment(value: 'new', label: Text('New person')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 12),
            if (_mode == 'existing') ...[
              TextField(
                controller: widget.searchController,
                decoration: const InputDecoration(
                  labelText: 'Search by name',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              if (query.isEmpty)
                const Text('Start typing to find a saved person.')
              else if (matches.isEmpty)
                Text(
                  "No one named '$query' yet — try New person instead.",
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: matches.length,
                    itemBuilder: (_, i) {
                      final p = matches[i];
                      return ListTile(
                        title: Text(p.name),
                        onTap: () => widget.onSubmit(existing: p),
                      );
                    },
                  ),
                ),
            ] else ...[
              TextField(
                controller: widget.newNameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Sarah',
                ),
                textCapitalization: TextCapitalization.words,
                autofocus: true,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: widget.onBack, child: const Text('Back')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (_mode == 'new')
          FilledButton(
            onPressed: () => widget.onSubmit(newName: widget.newNameController.text),
            child: const Text('Add'),
          ),
      ],
    );
  }
}
