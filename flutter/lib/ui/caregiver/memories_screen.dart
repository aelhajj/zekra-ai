import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../vision/exif.dart';
import '../shared/photo_source_picker.dart';

/// Caregiver-only screen. Cross-person memory list — distinct from the
/// per-person "Add Memory" form embedded in `manage_tab.dart` which forces a
/// single-person link. This screen lets the caregiver author a memory and
/// tag *several* people (a wedding involves many).
class MemoriesScreen extends ConsumerStatefulWidget {
  const MemoriesScreen({super.key});

  @override
  ConsumerState<MemoriesScreen> createState() => _MemoriesScreenState();
}

class _MemoriesScreenState extends ConsumerState<MemoriesScreen> {
  late final ZekraStore _store;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
  }

  Future<void> _addMemory() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const MemoryFormPage()),
    );
  }

  Future<void> _editMemory(MemoryEntity memory) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => MemoryFormPage(existing: memory)),
    );
  }

  Future<void> _deleteMemory(MemoryEntity memory) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete memory?'),
        content: Text('"${memory.title}" will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // Remove from each linked person before deleting the row, otherwise the
    // backlink leaves dangling references in person.memories.
    for (final person in memory.people) {
      person.memories.removeWhere((m) => m.uid == memory.uid);
      _store.putPerson(person);
    }
    _store.deleteMemory(memory.uid);
  }

  @override
  Widget build(BuildContext context) {
    final memories = [...?ref.watch(allMemoriesProvider).value]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return Scaffold(
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: FilledButton.icon(
                onPressed: _addMemory,
                icon: const Icon(Icons.favorite_outline),
                label: const Text('Add memory'),
              ),
            ),
            if (memories.isEmpty)
              const Expanded(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No memories yet.\n'
                      'Capture nostalgic moments — a wedding, a holiday, a '
                      'shared meal — and tag everyone who was there. The '
                      'patient sees these when they identify a face.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: memories.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) => _MemoryTile(
                    memory: memories[i],
                    onEdit: () => _editMemory(memories[i]),
                    onDelete: () => _deleteMemory(memories[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MemoryTile extends StatelessWidget {
  final MemoryEntity memory;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _MemoryTile({
    required this.memory,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = memory.people.map((p) => p.name).toList();
    final dateLine = memory.date;
    final photo = memory.photo.target;

    return ListTile(
      leading: photo != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Image.file(File(photo.filePath), fit: BoxFit.cover),
              ),
            )
          : const Icon(Icons.favorite, size: 28),
      title: Text(memory.title, style: theme.textTheme.titleMedium),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (dateLine != null && dateLine.isNotEmpty)
            Text(dateLine, style: theme.textTheme.bodySmall),
          if (names.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final name in names)
                    Chip(
                      label: Text(name),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
            ),
        ],
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
      onTap: onEdit,
      isThreeLine: names.isNotEmpty,
    );
  }
}

// ─── Form page (create + edit) ──────────────────────────────────────────────

class MemoryFormPage extends ConsumerStatefulWidget {
  final MemoryEntity? existing;

  /// When set, prefills the photo picker with this in-app PhotoEntity. Used by
  /// the post-ingest "Add memory" flow so the caregiver doesn't have to repick
  /// the photo they just uploaded.
  final PhotoEntity? prefilledPhoto;

  /// UIDs of people to preselect in the "People in this memory" chip set.
  /// The post-ingest flow passes the people detected in [prefilledPhoto] so
  /// they're already tagged when the caregiver lands on the form.
  final Set<String> prefilledPersonUids;

  const MemoryFormPage({
    super.key,
    this.existing,
    this.prefilledPhoto,
    this.prefilledPersonUids = const {},
  });

  @override
  ConsumerState<MemoryFormPage> createState() => _MemoryFormPageState();
}

class _MemoryFormPageState extends ConsumerState<MemoryFormPage> {
  late final ZekraStore _store;
  final _uuid = const Uuid();
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _dateController = TextEditingController();

  final Set<String> _selectedPersonUids = {};
  bool _isSaving = false;

  /// Path of the photo the caregiver picked for this memory (the in-app
  /// PhotoEntity's path when [_existingPhoto] is set, or a fresh gallery file
  /// when the caregiver picked from the camera roll). Null when the memory
  /// is text-only.
  String? _photoPath;

  /// Set when the picked photo is already in Zekra's library (the edit
  /// flow's prior memory.photo, OR a row chosen from "From Zekra photos").
  /// When non-null, save() reuses this entity instead of inserting a new row.
  PhotoEntity? _existingPhoto;
  PhotoMetadata? _photoMetadata;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    final existing = widget.existing;
    if (existing != null) {
      _titleController.text = existing.title;
      _descriptionController.text = existing.description;
      _dateController.text = existing.date ?? '';
      _selectedPersonUids.addAll(existing.people.map((p) => p.uid));
      final priorPhoto = existing.photo.target;
      if (priorPhoto != null) {
        _attachExistingPhoto(priorPhoto);
      }
    } else {
      _selectedPersonUids.addAll(widget.prefilledPersonUids);
      final prefilledPhoto = widget.prefilledPhoto;
      if (prefilledPhoto != null) {
        _attachExistingPhoto(prefilledPhoto);
        if (prefilledPhoto.dateTaken != null) {
          _dateController.text = prefilledPhoto.dateTaken!;
        }
      }
    }
  }

  void _attachExistingPhoto(PhotoEntity photo) {
    _photoPath = photo.filePath;
    _existingPhoto = photo;
    _photoMetadata = PhotoMetadata(
      dateTaken: photo.dateTaken,
      gpsLatitude: photo.gpsLatitude,
      gpsLongitude: photo.gpsLongitude,
      orientation: photo.orientation,
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  bool _isAutoDetected(String personUid) =>
      widget.prefilledPersonUids.contains(personUid);

  /// SELF first, then anyone Zekra auto-detected in this photo (so the
  /// caregiver sees those at the top and just confirms them), then the rest
  /// alphabetically. Keeps the chip ordering stable across rebuilds.
  List<PersonEntity> _sortPeopleForChips(List<PersonEntity> people) {
    final sorted = [...people];
    sorted.sort((a, b) {
      if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
      final aPriority = _isAutoDetected(a.uid) ? 0 : 1;
      final bPriority = _isAutoDetected(b.uid) ? 0 : 1;
      if (aPriority != bPriority) return aPriority - bPriority;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return sorted;
  }

  Future<void> _showAddPersonDialog() async {
    final nameController = TextEditingController();
    final relationController = TextEditingController();
    final created = await showDialog<PersonEntity>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Add someone'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'Sarah, Dr. Khoury',
                ),
                onSubmitted: (_) => Navigator.of(ctx).pop(_buildNewPerson(
                  nameController.text,
                  relationController.text,
                )),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: relationController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'How they know the patient (optional)',
                  hintText: 'daughter, neighbour, doctor',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(_buildNewPerson(
                nameController.text,
                relationController.text,
              )),
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
    nameController.dispose();
    relationController.dispose();
    if (created == null) return;
    _store.putPerson(created);
    if (!mounted) return;
    setState(() => _selectedPersonUids.add(created.uid));
  }

  PersonEntity? _buildNewPerson(String name, String relation) {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return null;
    return PersonEntity(
      uid: 'p_${_uuid.v4().substring(0, 12)}',
      name: trimmedName,
      relationship: relation.trim(),
    );
  }

  Future<void> _pickPhoto() async {
    final result = await pickPhotoSource(
      context,
      _store,
      // Currently-tagged people float to the top of "From Zekra photos" so
      // the caregiver lands on relevant photos when adding a memory for a
      // specific person (the per-person Add memory entrypoint).
      featuredPersonUids: _selectedPersonUids.toSet(),
    );
    if (result == null) return;
    setState(() {
      _photoPath = result.filePath;
      _existingPhoto = result.existingPhoto;
      _photoMetadata = result.metadata;
      // Prefill the date field from EXIF when the caregiver hasn't typed
      // anything yet — they can still overwrite it.
      final dateTaken = result.metadata?.dateTaken;
      if (dateTaken != null && _dateController.text.trim().isEmpty) {
        _dateController.text = dateTaken;
      }
    });
  }

  void _clearPhoto() {
    setState(() {
      _photoPath = null;
      _existingPhoto = null;
      _photoMetadata = null;
    });
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isSaving = true);

    // On edit, refetch the live row by uid so the obxId is current — a fresh
    // MemoryEntity(obxId=0) with the same unique uid would throw
    // UniqueViolationException.
    final widgetExisting = widget.existing;
    final MemoryEntity memory;
    final String now = DateTime.now().toIso8601String();
    final dateText = _dateController.text.trim();
    if (widgetExisting != null) {
      final live = _store.getMemoryByUid(widgetExisting.uid) ?? widgetExisting;
      live.title = _titleController.text.trim();
      live.description = _descriptionController.text.trim();
      live.date = dateText.isEmpty ? null : dateText;
      live.updatedAt = now;
      memory = live;
    } else {
      memory = MemoryEntity(
        uid: 'mem_${_uuid.v4()}',
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        date: dateText.isEmpty ? null : dateText,
        createdAt: now,
        updatedAt: now,
      );
    }

    try {
      // Photo handling: three cases.
      //   1) Caregiver picked an in-app PhotoEntity (edit-flow re-attach OR
      //      "From Zekra photos") → reuse the entity so we don't duplicate
      //      rows, EXIF, faces, or place links.
      //   2) Caregiver picked a fresh gallery photo → create PhotoEntity,
      //      run EXIF place-match, link it.
      //   3) Cleared the photo → leave memory.photo null. The prior
      //      PhotoEntity (if any) stays — it may be referenced elsewhere.
      if (_existingPhoto != null) {
        memory.photo.target = _existingPhoto;
      } else if (_photoPath != null) {
        final metadata = _photoMetadata ?? await extractMetadata(_photoPath!);
        final newPhoto = PhotoEntity(
          uid: 'ph_${_uuid.v4().substring(0, 12)}',
          filePath: _photoPath!,
          label: '',
          dateTaken: metadata.dateTaken,
          gpsLatitude: metadata.gpsLatitude,
          gpsLongitude: metadata.gpsLongitude,
          orientation: metadata.orientation,
        );
        if (metadata.gpsLatitude != null && metadata.gpsLongitude != null) {
          newPhoto.place.target = _store.findPlaceForCoordinates(
            metadata.gpsLatitude!,
            metadata.gpsLongitude!,
          );
        }
        _store.putPhoto(newPhoto);
        memory.photo.target = newPhoto;
      }

      _store.putMemory(memory);

      // Diff against the prior linked-people set so removals actually take
      // effect on edit. ToMany.add is idempotent; .removeWhere handles the
      // backlink un-link.
      final priorPersonUids =
          widgetExisting?.people.map((p) => p.uid).toSet() ?? {};
      final addedUids = _selectedPersonUids.difference(priorPersonUids);
      final removedUids = priorPersonUids.difference(_selectedPersonUids);

      for (final personUid in addedUids) {
        final person = _store.getPersonByUid(personUid);
        if (person == null) continue;
        person.memories.add(memory);
        _store.putPerson(person);
      }
      for (final personUid in removedUids) {
        final person = _store.getPersonByUid(personUid);
        if (person == null) continue;
        person.memories.removeWhere((m) => m.uid == memory.uid);
        _store.putPerson(person);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn\'t save: $e')),
        );
      }
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final people = _store.listPeople();
    final isEdit = widget.existing != null;

    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? 'Edit memory' : 'New memory')),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextFormField(
                controller: _titleController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  hintText: 'Wedding day, Trip to Paris',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Title is required' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _descriptionController,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'What happened?',
                  hintText: 'Who was there, what made it special',
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Description is required'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _dateController,
                decoration: const InputDecoration(
                  labelText: 'Date (optional)',
                  hintText: '1985, Summer 2003',
                ),
              ),
              const SizedBox(height: 24),
              Text('Photo (optional)', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              _PhotoPickerTile(
                photoPath: _photoPath,
                metadata: _photoMetadata,
                onPick: _pickPhoto,
                onClear: _clearPhoto,
              ),
              const SizedBox(height: 24),
              Text('People in this memory', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Tap to tag. Anyone Zekra already recognized in this photo is '
                'pinned to the top.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final person in _sortPeopleForChips(people))
                    FilterChip(
                      avatar: _isAutoDetected(person.uid)
                          ? Icon(Icons.face,
                              size: 18, color: theme.colorScheme.primary)
                          : null,
                      label: Text(person.name),
                      selected: _selectedPersonUids.contains(person.uid),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _selectedPersonUids.add(person.uid);
                        } else {
                          _selectedPersonUids.remove(person.uid);
                        }
                      }),
                    ),
                  // Inline "+ Add someone" affordance so the caregiver doesn't
                  // have to back out to the People tab when a face wasn't
                  // recognised — they can name them on the spot and the new
                  // PersonEntity drops into the graph + this memory.
                  ActionChip(
                    avatar: const Icon(Icons.person_add_alt_1, size: 18),
                    label: const Text('Add someone'),
                    onPressed: _showAddPersonDialog,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _isSaving ? null : _save,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save),
                label: Text(
                  _isSaving
                      ? 'Saving…'
                      : (isEdit ? 'Save changes' : 'Create memory'),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Photo picker tile (shared with manage_tab's per-person form) ───────────

class _PhotoPickerTile extends StatelessWidget {
  final String? photoPath;
  final PhotoMetadata? metadata;
  final VoidCallback onPick;
  final VoidCallback onClear;

  const _PhotoPickerTile({
    required this.photoPath,
    required this.metadata,
    required this.onPick,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (photoPath == null) {
      return OutlinedButton.icon(
        onPressed: onPick,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('Attach a photo'),
      );
    }
    final exifLines = <String>[];
    final m = metadata;
    if (m != null) {
      if (m.dateTaken != null) exifLines.add('Taken ${m.dateTaken}');
      if (m.gpsLatitude != null && m.gpsLongitude != null) {
        exifLines.add(
          'GPS ${m.gpsLatitude!.toStringAsFixed(4)}, '
          '${m.gpsLongitude!.toStringAsFixed(4)}',
        );
      }
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Image.file(File(photoPath!), fit: BoxFit.cover),
          ),
          if (exifLines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Text(
                exifLines.join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Row(
            children: [
              TextButton.icon(
                onPressed: onPick,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Replace'),
              ),
              TextButton.icon(
                onPressed: onClear,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
