import 'dart:io';

import 'package:flutter/material.dart';

import '../../agent/tool_attachments.dart';
import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../shared/patient_copy.dart';
import '../shared/theme.dart';
import 'memory_detail_screen.dart';

/// Patient-facing read-only view of a person resolved by `tell_me_about`.
///
/// Pushed from the chat tab when the patient taps a [PersonAttachment]
/// card. The store query happens here (not in the attachment) so the
/// detail view always reflects current ObjectBox state — newly added
/// photos or memories show up without a fresh `tell_me_about` round-trip.
/// No edit/delete affordances on this screen; the caregiver-side
/// [_PersonDetailPage] in `manage_tab.dart` owns mutations.
class PersonDetailScreen extends StatelessWidget {
  final PersonAttachment attachment;

  const PersonDetailScreen({super.key, required this.attachment});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final store = zekraStore;
    final person = store.getPersonByUid(attachment.personUid);

    // Live ObjectBox reads so the screen reflects today's photo + memory
    // state, not whatever was frozen into the attachment at dispatch time.
    final photoPaths = person == null
        ? attachment.photoPaths
        : _resolvePersonPhotos(person);
    final memories = person == null
        ? const <MemoryEntity>[]
        : store.memoriesForPerson(person.uid);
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
  for (final face in person.faceDetections) {
    final photo = face.photo.target;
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
