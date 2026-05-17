import 'dart:io';

import 'package:flutter/material.dart';

import '../../../data/zekra_store.dart';
import '../../../models/entities.dart';
import '../../shared/theme.dart';
import '../memories_screen.dart';

/// Bottom-sheet that shows the tapped photo with edit/add memory + delete
/// affordances. Pops on completion. The parent's onChanged refreshes the
/// person profile so the photo grid / memories list reflect any changes.
class PhotoActionSheet extends StatelessWidget {
  final PhotoEntity photo;
  final ZekraStore store;
  final VoidCallback onChanged;

  /// When non-null, shows a "Set as profile photo" action that pins the face
  /// crop of this person inside [photo] as their avatar across the app.
  /// Null in surfaces that aren't person-scoped (e.g. orphaned photo lists).
  final PersonEntity? person;

  const PhotoActionSheet({
    super.key,
    required this.photo,
    required this.store,
    required this.onChanged,
    this.person,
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

  // Picks the face of [person] inside this photo (highest detection score
  // when the photo has multiple crops of them). Null when this person isn't
  // tagged in this photo — used to hide the "Set as profile photo" action.
  FaceDetectionEntity? _faceForPerson() {
    if (person == null) return null;
    final faces = store
        .facesForPhoto(photo.uid)
        .where((f) => f.person.target?.uid == person!.uid)
        .toList()
      ..sort((a, b) => b.detectionScore.compareTo(a.detectionScore));
    return faces.firstOrNull;
  }

  Future<void> _setAsProfilePhoto(BuildContext context) async {
    final face = _faceForPerson();
    if (face == null || person == null) return;
    store.setPrimaryFace(person!.uid, face.uid);
    onChanged();
    if (!context.mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("Profile photo set for ${person!.name}")),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final attached = store.memoriesForPhoto(photo.uid).firstOrNull;
    final media = MediaQuery.of(context);
    final personFace = _faceForPerson();
    final isAlreadyPrimary =
        personFace != null && person?.primaryFaceUid == personFace.uid;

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
                icon: Icon(
                  attached == null
                      ? Icons.auto_stories_outlined
                      : Icons.edit_outlined,
                ),
                label: Text(attached == null ? 'Add memory' : 'Edit memory'),
              ),
              if (personFace != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: isAlreadyPrimary
                      ? null
                      : () => _setAsProfilePhoto(context),
                  icon: Icon(
                    isAlreadyPrimary
                        ? Icons.check_circle
                        : Icons.account_circle_outlined,
                  ),
                  label: Text(
                    isAlreadyPrimary
                        ? 'Profile photo for ${person!.name}'
                        : 'Set as ${person!.name}\'s profile photo',
                  ),
                ),
              ],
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
