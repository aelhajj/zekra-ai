import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../vision/exif.dart';

/// Result of a unified photo pick — either a fresh file from the OS gallery,
/// or an in-app [PhotoEntity] the caregiver already ingested.
///
/// When [existingPhoto] is non-null, the form should re-use that entity
/// (preserving uid, EXIF, place, faces) instead of inserting a new row.
class PhotoPickResult {
  final String filePath;
  final PhotoMetadata? metadata;
  final PhotoEntity? existingPhoto;

  const PhotoPickResult({
    required this.filePath,
    this.metadata,
    this.existingPhoto,
  });
}

/// Show a sheet that lets the caregiver pick from the OS gallery OR from
/// photos already saved in Zekra's photo library. Returns null if the
/// caregiver dismisses the sheet.
///
/// Centralised because every memory form needs both paths — the prior
/// gallery-only flow forced caregivers to re-pick a photo they had just
/// uploaded in the ingest tab, and silently spawned a duplicate
/// [PhotoEntity] each time.
Future<PhotoPickResult?> pickPhotoSource(
  BuildContext context,
  ZekraStore store, {
  /// Photos featuring any of these people (via face.person OR memory.people)
  /// float to the top of the "From Zekra photos" grid. The caller passes the
  /// memory's already-tagged people so the most relevant photos are easy to
  /// reach when adding a memory for a specific person.
  Set<String> featuredPersonUids = const {},
}) async {
  return showModalBottomSheet<PhotoPickResult>(
    context: context,
    showDragHandle: true,
    builder: (sheetCtx) => _PhotoSourceSheet(
      store: store,
      featuredPersonUids: featuredPersonUids,
    ),
  );
}

class _PhotoSourceSheet extends StatefulWidget {
  final ZekraStore store;
  final Set<String> featuredPersonUids;

  const _PhotoSourceSheet({
    required this.store,
    required this.featuredPersonUids,
  });

  @override
  State<_PhotoSourceSheet> createState() => _PhotoSourceSheetState();
}

class _PhotoSourceSheetState extends State<_PhotoSourceSheet> {
  late final int _inAppCount;

  @override
  void initState() {
    super.initState();
    _inAppCount = widget.store.listPhotos().length;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Row(
              children: [
                Text('Choose a photo', style: theme.textTheme.titleMedium),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('From phone gallery'),
            subtitle: const Text('Pick a new photo from your camera roll'),
            onTap: () async {
              final XFile? picked;
              try {
                picked = await ImagePicker()
                    .pickImage(source: ImageSource.gallery);
              } on PlatformException catch (e) {
                debugPrint('photo_source_picker: pickImage failed: $e');
                if (!context.mounted) return;
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not open the gallery — check '
                        "Zekra's photo permission and try again."),
                  ),
                );
                return;
              }
              if (picked == null) {
                if (context.mounted) Navigator.of(context).pop();
                return;
              }
              final metadata = await extractMetadata(picked.path);
              if (!context.mounted) return;
              Navigator.of(context).pop(
                PhotoPickResult(filePath: picked.path, metadata: metadata),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.collections_outlined),
            title: const Text('From Zekra photos'),
            subtitle: Text(
              _inAppCount == 0
                  ? 'No photos uploaded yet'
                  : '$_inAppCount already in your library',
            ),
            enabled: _inAppCount > 0,
            onTap: () async {
              final chosen = await Navigator.of(context).push<PhotoEntity>(
                MaterialPageRoute(
                  builder: (_) => _ZekraPhotoGridPage(
                    store: widget.store,
                    featuredPersonUids: widget.featuredPersonUids,
                  ),
                ),
              );
              if (chosen == null) {
                if (context.mounted) Navigator.of(context).pop();
                return;
              }
              if (!context.mounted) return;
              Navigator.of(context).pop(PhotoPickResult(
                filePath: chosen.filePath,
                metadata: PhotoMetadata(
                  dateTaken: chosen.dateTaken,
                  gpsLatitude: chosen.gpsLatitude,
                  gpsLongitude: chosen.gpsLongitude,
                  orientation: chosen.orientation,
                ),
                existingPhoto: chosen,
              ));
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Grid view of every [PhotoEntity] in the store. Tapping one returns it via
/// `Navigator.pop`. Photos missing from disk (a deleted file but a stale row)
/// are surfaced as a broken-image placeholder so the caregiver can still see
/// — and avoid — them.
class _ZekraPhotoGridPage extends StatelessWidget {
  final ZekraStore store;
  final Set<String> featuredPersonUids;

  const _ZekraPhotoGridPage({
    required this.store,
    required this.featuredPersonUids,
  });

  /// Photos featuring any uid in [featuredPersonUids] — either via a face
  /// embedding linked to that person, or via a memory tagged with them.
  bool _featuresAny(PhotoEntity photo) {
    if (featuredPersonUids.isEmpty) return false;
    for (final face in photo.faces) {
      final uid = face.person.target?.uid;
      if (uid != null && featuredPersonUids.contains(uid)) return true;
    }
    for (final memory in store.memoriesForPhoto(photo.uid)) {
      for (final person in memory.people) {
        if (featuredPersonUids.contains(person.uid)) return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final all = store.listPhotos();
    // Two passes so the featured section keeps its newest-first ordering
    // independent of the rest.
    final featured = <PhotoEntity>[];
    final rest = <PhotoEntity>[];
    for (final photo in all) {
      (_featuresAny(photo) ? featured : rest).add(photo);
    }
    int byUploaded(PhotoEntity a, PhotoEntity b) =>
        b.uploadedAt.compareTo(a.uploadedAt);
    featured.sort(byUploaded);
    rest.sort(byUploaded);
    final photos = [...featured, ...rest];
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Pick a photo')),
      body: SafeArea(
        top: false,
        child: photos.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    'No photos in your library yet. Upload some from the '
                    'People tab first.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              )
            : GridView.builder(
                padding: const EdgeInsets.all(8),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                ),
                itemCount: photos.length,
                itemBuilder: (_, i) {
                  final photo = photos[i];
                  final file = File(photo.filePath);
                  return InkWell(
                    onTap: () => Navigator.of(context).pop(photo),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: file.existsSync()
                          ? Image.file(
                              file,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const _MissingPhotoTile(),
                            )
                          : const _MissingPhotoTile(),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _MissingPhotoTile extends StatelessWidget {
  const _MissingPhotoTile();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      color: colors.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.broken_image_outlined, color: colors.onSurfaceVariant),
    );
  }
}
