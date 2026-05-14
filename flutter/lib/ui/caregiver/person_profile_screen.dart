import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/relations.dart';
import '../shared/theme.dart';
import 'manage_tab.dart';
import 'patient_profile_screen.dart';
import 'memories_screen.dart';
import 'people_graph_screen.dart';

/// Full caregiver-side profile for one person. Editable name + description
/// at the top, then their photos, memories, and relationships, with
/// "Add memory" and "Add photos" affordances scoped to this person.
class PersonProfileScreen extends ConsumerStatefulWidget {
  final String personUid;

  const PersonProfileScreen({super.key, required this.personUid});

  @override
  ConsumerState<PersonProfileScreen> createState() =>
      _PersonProfileScreenState();
}

class _PersonProfileScreenState extends ConsumerState<PersonProfileScreen> {
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  bool _initialised = false;
  bool _dirty = false;

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _seedControllers(PersonEntity person) {
    if (_initialised) return;
    _nameController.text = person.name;
    _descriptionController.text = person.description ?? '';
    _initialised = true;
  }

  /// Every SELF↔person edge expressed as a [RelationRole]. A person can hold
  /// multiple roles concurrently (e.g. spouse AND caregiver), so the chip row
  /// is multi-select rather than single. Returns an empty set when there are
  /// no edges (the person renders as "family").
  Set<String> _currentSelfRoles(PersonEntity person, RelationGraphSnapshot g) {
    final selfUid = g.selfUid;
    if (selfUid == null) return const {};
    final roles = <String>{};
    for (final edge in g.relationships) {
      final fromUid = edge.fromPerson.target?.uid;
      final toUid = edge.toPerson.target?.uid;
      final touchesPair = (fromUid == selfUid && toUid == person.uid) ||
          (fromUid == person.uid && toUid == selfUid);
      if (!touchesPair) continue;
      switch (edge.relationType) {
        case RelationType.parent:
          roles.add(
              fromUid == person.uid ? RelationRole.parent : RelationRole.child);
        case RelationType.spouse:
          roles.add(RelationRole.spouse);
        case RelationType.sibling:
          roles.add(RelationRole.sibling);
        case RelationType.doctor:
          roles.add(RelationRole.doctor);
        case RelationType.friend:
          roles.add(RelationRole.friend);
        case RelationType.neighbor:
          roles.add(RelationRole.neighbor);
        case RelationType.caregiver:
          roles.add(RelationRole.caregiver);
      }
    }
    return roles;
  }

  void _toggleSelfRole(PersonEntity person, String role, {required bool on}) {
    final store = ref.read(zekraStoreProvider);
    final self = store.selfPerson();
    if (self == null) return;
    final (fromUid, toUid, type) = RelationRole.canonicalize(
      selfUid: self.uid,
      relativeUid: person.uid,
      role: role,
    );
    if (on) {
      if (RelationType.singletonFor.contains(type)) {
        store.removeAllRelationshipsOfTypeFor(self.uid, type);
      }
      store.writeRelationship(fromUid, toUid, type);
    } else {
      store.removeRelationshipOfType(self.uid, person.uid, type);
    }
    setState(() {});
  }

  void _save(PersonEntity person) {
    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name cannot be empty.')),
      );
      return;
    }
    person.name = newName;
    final desc = _descriptionController.text.trim();
    person.description = desc.isEmpty ? null : desc;
    ref.read(zekraStoreProvider).putPerson(person);
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved.'), duration: Duration(seconds: 1)),
    );
  }

  Future<void> _addMemory(PersonEntity person) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MemoryFormPage(
          prefilledPersonUids: {person.uid},
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openPhotoSheet(PhotoEntity photo) async {
    final store = ref.read(zekraStoreProvider);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // useSafeArea inset for the Android 3-button nav bar (otherwise the
      // bottom Delete button sits half-hidden under the system bar on Pixel
      // gesture-nav-off devices).
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _PhotoActionSheet(
        photo: photo,
        store: store,
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Future<void> _addPhotos() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Add photos')),
          body: const ManageTab(),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _confirmDelete(PersonEntity person) async {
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
    if (confirmed != true || !mounted) return;
    ref.read(zekraStoreProvider).deletePerson(person.uid);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(zekraStoreProvider);
    final snapshot = ref.watch(relationGraphSnapshotProvider).maybeWhen(
          data: (s) => s,
          orElse: () => store.relationGraphSnapshot(),
        );
    final person = store.getPersonByUid(widget.personUid);

    if (person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Person not found.')),
      );
    }
    _seedControllers(person);

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final relation = person.isSelf
        ? 'the patient'
        : describeRelationToSelf(person.uid, snapshot);
    final personPhotos = _resolvePersonPhotos(person);
    final heroPath = personPhotos.isNotEmpty ? personPhotos.first.filePath : null;
    final memories = store.memoriesForPerson(person.uid);
    final atomicEdges = _atomicEdgeLabels(person, snapshot);

    return Scaffold(
      appBar: AppBar(
        title: Text(person.name),
        actions: [
          if (_dirty)
            TextButton(
              onPressed: () => _save(person),
              child: const Text('Save'),
            ),
          if (!person.isSelf)
            IconButton(
              tooltip: 'Delete person',
              onPressed: () => _confirmDelete(person),
              icon: Icon(Icons.delete_outline, color: colors.error),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (heroPath != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => _openPhotoSheet(personPhotos.first),
                    child: Image.file(
                      File(heroPath),
                      height: 240,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              )
            else
              Center(
                child: CircleAvatar(
                  radius: 56,
                  backgroundColor: colors.primaryContainer,
                  child: Text(
                    person.name.isNotEmpty
                        ? person.name[0].toUpperCase()
                        : '?',
                    style: theme.textTheme.displayLarge
                        ?.copyWith(color: colors.onPrimaryContainer),
                  ),
                ),
              ),
            gapMedium,
            if (relation.isNotEmpty && relation != 'unknown')
              Text(
                relation,
                style: theme.textTheme.titleMedium
                    ?.copyWith(color: colors.primary),
              ),
            gapMedium,

            if (!person.isSelf) ...[
              _LabeledField(
                icon: Icons.family_restroom,
                label: 'Relation to patient',
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final role in RelationRole.all)
                      FilterChip(
                        label: Text(RelationRole.label(role)),
                        selected:
                            _currentSelfRoles(person, snapshot).contains(role),
                        onSelected: (selected) => _toggleSelfRole(
                            person, role, on: selected),
                      ),
                  ],
                ),
              ),
              gapMedium,
              _LabeledField(
                icon: Icons.wc_rounded,
                label: 'Gender',
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final entry in const [
                      ('female', 'Female'),
                      ('male', 'Male'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: person.gender == entry.$1,
                        onSelected: (selected) {
                          person.gender = selected ? entry.$1 : null;
                          ref.read(zekraStoreProvider).putPerson(person);
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
              gapMedium,
            ],

            // Editable form
            if (person.isSelf) ...[
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PatientProfileScreen(),
                  ),
                ),
                icon: const Icon(Icons.edit_outlined, size: 20),
                label: const Text('Edit patient profile'),
              ),
              if (person.description != null &&
                  person.description!.trim().isNotEmpty) ...[
                gapMedium,
                _LabeledField(
                  icon: Icons.notes_rounded,
                  label: 'About',
                  child: Text(
                    person.description!,
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              ],
            ] else ...[
              _LabeledField(
                icon: Icons.person_outline_rounded,
                label: 'Name',
                child: TextField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Full name'),
                  onChanged: (_) {
                    if (!_dirty) setState(() => _dirty = true);
                  },
                ),
              ),
              gapMedium,
              _LabeledField(
                icon: Icons.notes_rounded,
                label: 'About',
                child: TextField(
                  controller: _descriptionController,
                  minLines: 3,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Background, interests, things to mention',
                  ),
                  onChanged: (_) {
                    if (!_dirty) setState(() => _dirty = true);
                  },
                ),
              ),
              if (_dirty) ...[
                gapMedium,
                FilledButton.icon(
                  onPressed: () => _save(person),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Save changes'),
                ),
              ],
            ],

            gapLarge,

            // Per-person actions
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _addMemory(person),
                    icon: const Icon(Icons.auto_stories_outlined, size: 20),
                    label: const Text('Add memory'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _addPhotos,
                    icon: const Icon(Icons.add_photo_alternate_outlined,
                        size: 20),
                    label: const Text('Add photos'),
                  ),
                ),
              ],
            ),

            if (personPhotos.length > 1) ...[
              gapLarge,
              _SectionLabel(label: 'Photos', count: personPhotos.length),
              gapSmall,
              _PhotoGrid(
                photos: personPhotos.skip(1).toList(),
                onTap: (photo) => _openPhotoSheet(photo),
              ),
            ],

            if (memories.isNotEmpty) ...[
              gapLarge,
              _SectionLabel(label: 'Memories', count: memories.length),
              gapSmall,
              for (final memory in memories) _MemoryCard(memory: memory),
            ],

            gapLarge,
            _SectionLabel(
              label: 'Relationships',
              count: atomicEdges.isEmpty ? null : atomicEdges.length,
            ),
            gapSmall,
            if (atomicEdges.isEmpty)
              Text(
                'No relationships recorded yet.',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              )
            else
              for (final label in atomicEdges)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text('• $label', style: theme.textTheme.bodyLarge),
                ),
            gapSmall,
            OutlinedButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AddRelativeSheet(anchor: person),
              ),
              icon: const Icon(Icons.person_add_alt_1, size: 20),
              label: const Text('Add relative'),
            ),
          ],
        ),
      ),
    );
  }
}

List<PhotoEntity> _resolvePersonPhotos(PersonEntity person) {
  final seen = <String>{};
  final photos = <PhotoEntity>[];
  // 1) Photos where ArcFace pinned a face to this person.
  for (final face in person.faceDetections) {
    final photo = face.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  // 2) Photos attached to memories the caregiver tagged this person in —
  //    covers the case where the embedder missed them but the caregiver said
  //    "yes, she's in this one" via the Add someone chip.
  for (final memory in person.memories) {
    final photo = memory.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  photos.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
  return photos;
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
      if (fromUid != person.uid) continue;
      labels.add('$type of ${g.peopleByUid[toUid]?.name ?? toUid}');
    } else {
      final otherUid = fromUid == person.uid ? toUid : fromUid;
      labels.add('$type — ${g.peopleByUid[otherUid]?.name ?? otherUid}');
    }
  }
  return labels;
}

class _LabeledField extends StatelessWidget {
  final IconData icon;
  final String label;
  final Widget child;

  const _LabeledField({
    required this.icon,
    required this.label,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;
  final int? count;
  const _SectionLabel({required this.label, this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: theme.textTheme.titleLarge),
        if (count != null) ...[
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.titleMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  final List<PhotoEntity> photos;
  final ValueChanged<PhotoEntity> onTap;
  const _PhotoGrid({required this.photos, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: photos.length,
      itemBuilder: (context, index) {
        final photo = photos[index];
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => onTap(photo),
              child: Image.file(File(photo.filePath), fit: BoxFit.cover),
            ),
          ),
        );
      },
    );
  }
}

/// Bottom-sheet that shows the tapped photo with edit/add memory + delete
/// affordances. Pops on completion. The parent's onChanged refreshes the
/// person profile so the photo grid / memories list reflect any changes.
class _PhotoActionSheet extends StatelessWidget {
  final PhotoEntity photo;
  final ZekraStore store;
  final VoidCallback onChanged;

  const _PhotoActionSheet({
    required this.photo,
    required this.store,
    required this.onChanged,
  });

  Future<void> _editMemory(BuildContext context) async {
    final attached = store.memoriesForPhoto(photo.uid).firstOrNull;
    final detectedPeople = store
        .facesForPhoto(photo.uid)
        .map((f) => f.person.target?.uid)
        .whereType<String>()
        .toSet();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MemoryFormPage(
          existing: attached,
          prefilledPhoto: attached == null ? photo : null,
          prefilledPersonUids: attached == null ? detectedPeople : const {},
        ),
      ),
    );
    if (saved == true) {
      onChanged();
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final attached = store.memoriesForPhoto(photo.uid).firstOrNull;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this photo?'),
        content: Text(
          attached == null
              ? 'The photo and its face detections will be removed. '
                'Other people in this photo will lose this image too.'
              : 'The photo and its attached memory "${attached.title}" '
                'will be removed.',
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (attached != null) store.deleteMemory(attached.uid);
    store.deletePhoto(photo.uid);
    onChanged();
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final attached = store.memoriesForPhoto(photo.uid).firstOrNull;
    final media = MediaQuery.of(context);

    // viewInsets covers the keyboard; viewPadding covers the system nav bar.
    // Add both so the Delete button is never clipped by Android's 3-button
    // nav and the form scrolls above the soft keyboard.
    return Padding(
      padding: EdgeInsets.only(
        bottom: media.viewInsets.bottom + media.viewPadding.bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.9),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.file(
                  File(photo.filePath),
                  height: 260,
                  fit: BoxFit.cover,
                ),
              ),
              gapMedium,
              if (attached != null) ...[
                Text('Memory', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(attached.title, style: theme.textTheme.titleMedium),
                if (attached.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(attached.description, style: theme.textTheme.bodyMedium),
                ],
                if (attached.date != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    attached.date!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                gapMedium,
              ] else ...[
                Text(
                  'No memory attached to this photo yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                gapMedium,
              ],
              FilledButton.icon(
                onPressed: () => _editMemory(context),
                icon: Icon(attached == null
                    ? Icons.auto_stories_outlined
                    : Icons.edit_outlined),
                label: Text(attached == null ? 'Add memory' : 'Edit memory'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _confirmDelete(context),
                icon: Icon(Icons.delete_outline, color: colors.error),
                label: Text(
                  'Delete photo',
                  style: TextStyle(color: colors.error),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: colors.error.withValues(alpha: 0.4)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemoryCard extends StatelessWidget {
  final MemoryEntity memory;
  const _MemoryCard({required this.memory});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photoPath = memory.photo.target?.filePath;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (photoPath != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(photoPath),
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(memory.title, style: theme.textTheme.titleMedium),
                  if (memory.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(memory.description, style: theme.textTheme.bodyMedium),
                  ],
                  if (memory.date != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      memory.date!,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
