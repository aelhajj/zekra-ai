import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../vision/relations.dart';
import 'manage_tab.dart';
import 'memories_screen.dart';
import 'person_profile_screen.dart';

/// Card grid view of the patient's people graph. Each card shows the
/// person's most recent face thumbnail (or initial), their name, the kinship
/// relation to SELF, and a count of attached photos. Tapping the card opens
/// the same person sheet the kinship graph uses.
///
/// Replaces the kinship-tree-only People tab as the default. A "View graph"
/// chip in the top-right opens [PeopleGraphScreen] for caregivers who want
/// to verify the kinship structure.
enum _PeopleFilter { all, family, friends, care, other }

extension _PeopleFilterLabel on _PeopleFilter {
  String get label => switch (this) {
        _PeopleFilter.all => 'All',
        _PeopleFilter.family => 'Family',
        _PeopleFilter.friends => 'Friends',
        _PeopleFilter.care => 'Care',
        _PeopleFilter.other => 'Other',
      };

  IconData get icon => switch (this) {
        _PeopleFilter.all => Icons.groups_2_outlined,
        _PeopleFilter.family => Icons.family_restroom_rounded,
        _PeopleFilter.friends => Icons.emoji_people_outlined,
        _PeopleFilter.care => Icons.medical_services_outlined,
        _PeopleFilter.other => Icons.more_horiz_rounded,
      };
}

/// Classify a person into a filter bucket using the kinship snapshot. SELF
/// always lands in [_PeopleFilter.family] so it sticks with relatives.
_PeopleFilter _bucketFor(PersonEntity person, RelationGraphSnapshot? snap) {
  if (person.isSelf) return _PeopleFilter.family;
  if (snap == null) return _PeopleFilter.other;
  final label = describeRelationToSelf(person.uid, snap);
  const family = {
    'spouse', 'child', 'parent', 'sibling',
    'grandchild', 'grandparent', 'aunt/uncle', 'niece/nephew',
    'child-in-law', 'parent-in-law', 'sibling-in-law', 'family',
  };
  if (family.contains(label)) return _PeopleFilter.family;
  if (label == 'friend') return _PeopleFilter.friends;
  if (label == 'doctor' || label == 'caregiver') return _PeopleFilter.care;
  return _PeopleFilter.other;
}

class PeopleCardsScreen extends ConsumerStatefulWidget {
  const PeopleCardsScreen({super.key});

  @override
  ConsumerState<PeopleCardsScreen> createState() => _PeopleCardsScreenState();
}

class _PeopleCardsScreenState extends ConsumerState<PeopleCardsScreen> {
  _PeopleFilter _filter = _PeopleFilter.all;

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(zekraStoreProvider);
    final snapshot = ref.watch(relationGraphSnapshotProvider).value;
    final profile = ref.watch(patientProfileProvider);
    final patientName = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : (profile?.name ?? 'the patient');
    final allPeople = store.listPeople().toList()
      ..sort((a, b) {
        // SELF pinned to the top so the caregiver can attach memories /
        // photos to the patient themselves without scrolling. Then
        // faces-first so recognized family floats above unrecognized
        // clusters; finally alphabetical.
        if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
        final aHas = a.faceDetections.isNotEmpty ? 0 : 1;
        final bHas = b.faceDetections.isNotEmpty ? 0 : 1;
        if (aHas != bHas) return aHas - bHas;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    if (allPeople.isEmpty) {
      return _EmptyState(onAddPhotos: () => _openPhotoIngest(context));
    }

    // Per-filter counts, computed before applying the active filter so the
    // chip badges reflect the full population (caregiver can see "you have
    // 3 friends" without switching tabs).
    final counts = <_PeopleFilter, int>{
      _PeopleFilter.all: allPeople.length,
      for (final f in _PeopleFilter.values.where((f) => f != _PeopleFilter.all))
        f: allPeople.where((p) => _bucketFor(p, snapshot) == f).length,
    };

    final people = _filter == _PeopleFilter.all
        ? allPeople
        : allPeople
            .where((p) => _bucketFor(p, snapshot) == _filter)
            .toList();

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${people.length} ${people.length == 1 ? 'person' : 'people'}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                IconButton(
                  tooltip: 'All memories',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Memories')),
                        body: const MemoriesScreen(),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.favorite_outline),
                ),
                FilledButton.icon(
                  onPressed: () => _openPhotoIngest(context),
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
                  label: const Text('Add photos'),
                ),
              ],
            ),
          ),
          _FilterChipsRow(
            active: _filter,
            counts: counts,
            onChanged: (f) => setState(() => _filter = f),
          ),
          if (people.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Nobody in this group yet.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.66,
                ),
                itemCount: people.length,
                itemBuilder: (_, i) => _PersonCard(
                  person: people[i],
                  snapshot: snapshot,
                  patientName: patientName,
                  onTap: () => _openPersonSheet(context, people[i]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _openPersonSheet(BuildContext context, PersonEntity person) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PersonProfileScreen(personUid: person.uid),
      ),
    );
  }

  void _openPhotoIngest(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Add photos')),
          body: const ManageTab(),
        ),
      ),
    );
  }
}

class _FilterChipsRow extends StatelessWidget {
  final _PeopleFilter active;
  final Map<_PeopleFilter, int> counts;
  final ValueChanged<_PeopleFilter> onChanged;

  const _FilterChipsRow({
    required this.active,
    required this.counts,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _PeopleFilter.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final f = _PeopleFilter.values[i];
          final selected = f == active;
          final count = counts[f] ?? 0;
          final disabled = f != _PeopleFilter.all && count == 0;
          return FilterChip(
            selected: selected,
            onSelected: disabled ? null : (_) => onChanged(f),
            avatar: Icon(
              f.icon,
              size: 18,
              color: selected
                  ? theme.colorScheme.onPrimary
                  : theme.colorScheme.primary,
            ),
            label: Text(
              count == 0 ? f.label : '${f.label} · $count',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: selected
                    ? theme.colorScheme.onPrimary
                    : theme.colorScheme.onSurface,
              ),
            ),
            selectedColor: theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.surface,
            side: BorderSide(
              color: selected
                  ? Colors.transparent
                  : theme.colorScheme.outlineVariant
                      .withValues(alpha: 0.5),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            showCheckmark: false,
          );
        },
      ),
    );
  }
}

class _PersonCard extends StatelessWidget {
  final PersonEntity person;
  final RelationGraphSnapshot? snapshot;
  final String patientName;
  final VoidCallback onTap;

  const _PersonCard({
    required this.person,
    required this.snapshot,
    required this.patientName,
    required this.onTap,
  });

  String? _bestThumbnailPath() {
    if (person.faceDetections.isEmpty) return null;
    // ObjectBox ToMany has no inherent ordering — sort by detection score
    // descending so the clearest face wins.
    final sorted = person.faceDetections.toList()
      ..sort((a, b) => b.detectionScore.compareTo(a.detectionScore));
    final path = sorted.first.thumbnailPath;
    return path.isEmpty ? null : path;
  }

  String? _relation() {
    if (person.isSelf) return 'the patient';
    final snap = snapshot;
    if (snap == null) return null;
    final relation = composeNarrativeRelation(person.uid, snap);
    if (relation == 'unknown' || relation == 'you') return null;
    // Patient-side "your X" → caregiver-side "<patient>'s X".
    if (relation.startsWith('your ')) {
      return "$patientName's ${relation.substring(5)}";
    }
    return relation;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final thumb = _bestThumbnailPath();
    final relation = _relation();
    final photoCount = person.faceDetections.length;

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: thumb != null && File(thumb).existsSync()
                      ? Image.file(File(thumb), fit: BoxFit.cover)
                      : _InitialAvatar(name: person.name),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                person.name.isEmpty ? '(unnamed)' : person.name,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (relation != null)
                Text(
                  relation,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              const Spacer(),
              Row(
                children: [
                  Icon(Icons.photo_outlined,
                      size: 14, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(
                    photoCount == 0
                        ? 'No photos yet'
                        : '$photoCount ${photoCount == 1 ? 'photo' : 'photos'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InitialAvatar extends StatelessWidget {
  final String name;
  const _InitialAvatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final letter = name.isEmpty ? '?' : name[0].toUpperCase();
    return Container(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Center(
        child: Text(
          letter,
          style: theme.textTheme.displayLarge?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onAddPhotos;
  const _EmptyState({required this.onAddPhotos});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.people_outline,
                  size: 64,
                  color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 16),
              Text(
                'No people yet',
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Add a few photos and Zekra will find the faces — '
                'you just give them names.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onAddPhotos,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add photos'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
