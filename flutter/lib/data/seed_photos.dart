import 'dart:io';

import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/entities.dart';
import '../vision/face_embedder.dart';
import 'zekra_store.dart';

/// Maps a seeded person's `uid` (assigned at runtime by [seedDemoFamily]) to
/// the asset directory holding their reference photos. The folder names match
/// the lowercase first names used in `demo_seed.dart`; if the seed renames a
/// person, update this map.
const Map<String, String> _seedFolderForPersonName = {
  'omar': 'omar',
  'sarah': 'sarah',
  'mike': 'mike',
  'layla': 'layla',
  'dr. khoury': 'dr_khoury',
};

/// Result of seeding photos for one person.
class SeedPhotoResult {
  final int photoCount;
  final int faceCount;
  const SeedPhotoResult({required this.photoCount, required this.faceCount});

  static const empty = SeedPhotoResult(photoCount: 0, faceCount: 0);

  SeedPhotoResult plus(SeedPhotoResult other) => SeedPhotoResult(
        photoCount: photoCount + other.photoCount,
        faceCount: faceCount + other.faceCount,
      );
}

/// Reads bundled `assets/seed_family/{folder}/*` for [person], copies each
/// asset into the app docs dir (so the embedder and any future preview UI can
/// read it as a real [File]), runs face detection + ArcFace embedding, and
/// persists [PhotoEntity] + [FaceDetectionEntity] rows linked to [person].
///
/// Folders may be empty — the function returns [SeedPhotoResult.empty] in
/// that case rather than throwing, so a caregiver who only populates a few
/// folders still gets a partial seed.
Future<SeedPhotoResult> seedPhotosForPerson({
  required PersonEntity person,
  required ZekraStore store,
  required FaceEmbedder embedder,
}) async {
  final folder = _seedFolderForPersonName[person.name.toLowerCase()];
  if (folder == null) return SeedPhotoResult.empty;

  final assets = await _listAssetsUnder('assets/seed_family/$folder/');
  if (assets.isEmpty) return SeedPhotoResult.empty;

  const uuid = Uuid();
  final photoDir = await _seedPhotoDirectory();
  final thumbnailDir = await _thumbnailDirectory();

  var photoCount = 0;
  var faceCount = 0;

  for (final assetPath in assets) {
    final localPath = await _copyAssetToFile(assetPath, photoDir);
    if (localPath == null) continue;

    final photoUid = 'ph_${uuid.v4().substring(0, 12)}';
    final photo = PhotoEntity(
      uid: photoUid,
      filePath: localPath,
      label: person.name,
      caption: 'Demo photo of ${person.name}',
    );
    store.putPhoto(photo);
    photoCount += 1;

    final detections =
        await embedder.detectAll(localPath, photoUid, thumbnailDir);

    for (final det in detections) {
      final face = FaceDetectionEntity(
        uid: det.faceId,
        detectionScore: det.detectionScore,
        thumbnailPath: det.thumbnailPath,
        embedding: det.embedding,
      )..boundingBox = det.boundingBox;
      face.photo.target = photo;
      face.person.target = person;
      store.putFaceDetection(face);
      faceCount += 1;
    }
  }

  return SeedPhotoResult(photoCount: photoCount, faceCount: faceCount);
}

/// Lists every asset path bundled under [prefix] (e.g.
/// `assets/seed_family/omar/`). Filters out the `.gitkeep` placeholder so
/// empty folders don't pretend to have content.
Future<List<String>> _listAssetsUnder(String prefix) async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  return manifest
      .listAssets()
      .where((p) => p.startsWith(prefix) && !p.endsWith('/.gitkeep'))
      .toList()
    ..sort();
}

/// Writes [assetPath] from the bundle to a stable per-asset filename inside
/// [destinationDir] and returns the absolute path. Idempotent: if the file
/// already exists with the same byte length, we skip the write so repeated
/// seeds (or seeds after `Hot Restart`) don't churn flash storage.
Future<String?> _copyAssetToFile(
    String assetPath, String destinationDir) async {
  final filename = assetPath.split('/').last;
  final outPath = '$destinationDir/$filename';
  final out = File(outPath);

  final bytes = await rootBundle.load(assetPath);
  final asList = bytes.buffer.asUint8List(
    bytes.offsetInBytes,
    bytes.lengthInBytes,
  );

  if (out.existsSync() && out.lengthSync() == asList.length) {
    return outPath;
  }
  await out.writeAsBytes(asList, flush: true);
  return outPath;
}

Future<String> _seedPhotoDirectory() async {
  final dir = await getApplicationDocumentsDirectory();
  final out = Directory('${dir.path}/zekra-seed-photos');
  if (!out.existsSync()) out.createSync(recursive: true);
  return out.path;
}

Future<String> _thumbnailDirectory() async {
  final dir = await getApplicationDocumentsDirectory();
  final out = Directory('${dir.path}/zekra-thumbnails');
  if (!out.existsSync()) out.createSync(recursive: true);
  return out.path;
}
