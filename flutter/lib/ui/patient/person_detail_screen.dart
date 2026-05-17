import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/tool_attachments.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../shared/patient_copy.dart';
import '../shared/theme.dart';
import 'memory_detail_screen.dart';

/// Patient-facing read-only view of a person resolved by `tell_me_about`.
/// Reads from ObjectBox on mount so the view reflects current photos +
/// memories — not whatever was frozen into the attachment at dispatch.
class PersonDetailScreen extends ConsumerStatefulWidget {
  final PersonAttachment attachment;

  const PersonDetailScreen({super.key, required this.attachment});

  @override
  ConsumerState<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends ConsumerState<PersonDetailScreen> {
  late final List<String> _photoPaths;
  late final List<MemoryEntity> _memories;

  @override
  void initState() {
    super.initState();
    final store = ref.read(zekraStoreProvider);
    final person = store.getPersonByUid(widget.attachment.personUid);
    _photoPaths = person == null
        ? widget.attachment.photoPaths
        : _resolvePersonPhotos(person);
    _memories = person == null
        ? const <MemoryEntity>[]
        : store.memoriesForPerson(person.uid);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final store = ref.read(zekraStoreProvider);
    final attachment = widget.attachment;
    final photoPaths = _photoPaths;
    final memories = _memories;
    final heroPath = photoPaths.isNotEmpty ? photoPaths.first : null;

    return Scaffold(
      appBar: AppBar(title: Text(attachment.personName)),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (heroPath != null) ...[
              Hero(
                tag: attachment,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.file(
                    File(heroPath),
                    height: 280,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              gapMedium,
            ],
            Text(attachment.personName, style: theme.textTheme.headlineMedium),
            if (attachment.personRelation != null) ...[
              const SizedBox(height: 4),
              Text(
                attachment.personRelation!,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.primary,
                ),
              ),
            ],
            if (attachment.personDescription != null) ...[
              gapSmall,
              Text(
                attachment.personDescription!,
                style: theme.textTheme.bodyLarge,
              ),
            ],
            if (photoPaths.length > 1) ...[
              gapLarge,
              _SectionHeader(label: 'Photos', count: photoPaths.length),
              gapSmall,
              _PhotoGrid(photoPaths: photoPaths.skip(1).toList()),
            ],
            if (memories.isNotEmpty) ...[
              gapLarge,
              _SectionHeader(label: patientMemoryPlural, count: memories.length),
              gapSmall,
              for (final memory in memories)
                _MemoryListTile(memory: memory, store: store),
            ],
          ],
        ),
      ),
    );
  }
}

List<String> _resolvePersonPhotos(PersonEntity person) {
  final seen = <String>{};
  final photos = <PhotoEntity>[];
  // ArcFace-tagged photos.
  for (final face in person.faceDetections) {
    final photo = face.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  // Photos attached to memories tagged with this person — covers the case
  // where the embedder missed them but the caregiver said "yes, that's her"
  // by tagging the memory. Mirrors the caregiver-side resolvePersonPhotos.
  for (final memory in person.memories) {
    final photo = memory.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  photos.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
  return photos.map((p) => p.filePath).toList(growable: false);
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final int count;
  const _SectionHeader({required this.label, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: theme.textTheme.titleLarge),
        const SizedBox(width: 8),
        Text(
          '$count',
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  final List<String> photoPaths;
  const _PhotoGrid({required this.photoPaths});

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
      itemCount: photoPaths.length,
      itemBuilder: (context, index) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            File(photoPaths[index]),
            fit: BoxFit.cover,
          ),
        );
      },
    );
  }
}

class _MemoryListTile extends StatelessWidget {
  final MemoryEntity memory;
  final ZekraStore store;

  const _MemoryListTile({required this.memory, required this.store});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photoPath = memory.photo.target?.filePath;
    // One attachment instance shared between the Hero tag and the route's
    // destination — object identity is what links the source thumbnail to
    // the detail screen's hero image.
    final attachment = MemoryAttachment(
      memoryUid: memory.uid,
      memoryTitle: memory.title,
      memoryDate: memory.date,
      memoryDescription: memory.description,
      photoPath: photoPath,
    );

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MemoryDetailScreen(attachment: attachment),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (photoPath != null) ...[
                Hero(
                  tag: attachment,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(photoPath),
                      width: 64,
                      height: 64,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      memory.title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (memory.date != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        memory.date!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
