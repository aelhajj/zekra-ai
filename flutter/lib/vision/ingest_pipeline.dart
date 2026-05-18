import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import 'clustering.dart';
import 'exif.dart';
import 'face_embedder.dart';
import 'face_search.dart';
import 'math_utils.dart' as vec;

// ─── Data types for the ingest pipeline ─────────────────────────────────────

/// Result of running the ingest pipeline on a batch of photos.
class IngestResult {
  final String sessionId;
  final int photoCount;
  final List<Cluster> clusters;
  final List<MergeHint> mergeHints;

  /// Per-cluster face candidates from HNSW search.
  /// Key: cluster_id, Value: ranked candidates.
  final Map<String, List<FaceCandidate>> clusterCandidates;

  /// UIDs of the [PhotoEntity] rows imported in this run, in upload order.
  /// Used by the post-ingest "Add memory" flow to walk each new photo with
  /// its detected people pre-filled.
  final List<String> photoIds;

  /// Number of detected faces auto-assigned to an existing person via the
  /// HNSW high-confidence match (before clustering of remaining faces).
  /// Exposed so the post-ingest "Done" screen can report how many faces
  /// were recognized, not just how many clusters required review.
  final int autoAssignedFaceCount;

  IngestResult({
    required this.sessionId,
    required this.photoCount,
    required this.clusters,
    required this.mergeHints,
    required this.clusterCandidates,
    required this.photoIds,
    this.autoAssignedFaceCount = 0,
  });
}

/// Label assigned to a cluster by the caregiver.
sealed class ClusterLabel {}

class ExistingPersonLabel extends ClusterLabel {
  final String personUid;
  ExistingPersonLabel(this.personUid);
}

class NewPersonLabel extends ClusterLabel {
  final String name;
  final String relationship;

  /// Optional canonical kinship/role tag picked on the cluster card (parent /
  /// spouse / sibling / doctor / friend / neighbor / caregiver). When set,
  /// `applyClusterLabels` writes a `RelationshipEntity` from SELF in the same
  /// transaction as the dedupe pass so the role survives even when a sibling
  /// cluster picks the same name via the pending picker.
  final String? relationRole;

  /// Optional gender (`'female' | 'male' | null`) used only to refine narrative
  /// labels like sibling→sister/brother. Stored on `PersonEntity.gender`.
  final String? gender;
  NewPersonLabel(this.name,
      {this.relationship = '', this.relationRole, this.gender});
}

class SkipLabel extends ClusterLabel {}

// ─── Pipeline ───────────────────────────────────────────────────────────────

/// Run the full ingest pipeline on a list of image file paths.
///
/// Steps:
///   1. Import photos to ObjectBox
///   2. Detect faces in each photo
///   3. Search HNSW for matches on each face
///   4. Auto-assign high-confidence matches
///   5. Cluster remaining unassigned faces (DBSCAN)
///   6. Propose merge hints between clusters
///   7. Return review payload for the caregiver
Future<IngestResult> runIngestPipeline(
  ZekraStore store,
  FaceEmbedder embedder,
  List<String> imagePaths, {
  String? batchLabel,
}) async {
  const uuid = Uuid();
  final sessionId = 'sess_${uuid.v4().substring(0, 12)}';
  final thumbnailDir = await _thumbnailDirectory();
  final photoDir = await _photoDirectory();

  // Track every photo we insert so we can cascade-delete on a mid-run crash.
  // Without this, a detector wedge after the first few photos persists
  // PhotoEntity + FaceDetectionEntity rows that the caregiver can't see in
  // the review payload but still bloat HNSW search results on next ingest.
  final insertedPhotoUids = <String>[];

  try {
    return await _runIngestPipelineInner(
      store,
      embedder,
      imagePaths,
      sessionId: sessionId,
      thumbnailDir: thumbnailDir,
      photoDir: photoDir,
      batchLabel: batchLabel,
      insertedPhotoUids: insertedPhotoUids,
    );
  } catch (_) {
    for (final uid in insertedPhotoUids) {
      store.deletePhoto(uid);
    }
    rethrow;
  }
}

Future<IngestResult> _runIngestPipelineInner(
  ZekraStore store,
  FaceEmbedder embedder,
  List<String> imagePaths, {
  required String sessionId,
  required String thumbnailDir,
  required String photoDir,
  required String? batchLabel,
  required List<String> insertedPhotoUids,
}) async {
  const uuid = Uuid();

  // Step 1: Import photos
  final photos = <PhotoEntity>[];
  final photoDates = <String, String?>{};

  for (final path in imagePaths) {
    final photoUid = 'ph_${uuid.v4().substring(0, 12)}';
    final metadata = await extractMetadata(path);
    final dateTaken = metadata.dateTaken;
    final persistedPath = await _persistPickedPhoto(path, photoUid, photoDir);

    final photo = PhotoEntity(
      uid: photoUid,
      filePath: persistedPath,
      label: batchLabel ?? '',
      dateTaken: dateTaken,
      gpsLatitude: metadata.gpsLatitude,
      gpsLongitude: metadata.gpsLongitude,
      orientation: metadata.orientation,
    );

    // GPS-driven place inference: if EXIF carries coordinates and they fall
    // inside a saved place's radius, auto-link.
    if (metadata.gpsLatitude != null && metadata.gpsLongitude != null) {
      final matched = store.findPlaceForCoordinates(
        metadata.gpsLatitude!,
        metadata.gpsLongitude!,
      );
      if (matched != null) photo.place.target = matched;
    }

    store.putPhoto(photo);
    insertedPhotoUids.add(photoUid);
    photos.add(photo);
    photoDates[photoUid] = dateTaken;
  }

  debugPrint('Ingest: ${photos.length} photos imported');

  // Step 2: Detect faces in each photo (one at a time to manage memory)
  final allDetections = <DetectedFace>[];

  // Bail out the whole ingest run after this many consecutive failures —
  // one bad image is normal (corrupt/unsupported), but a streak almost
  // always means the detector itself is wedged (model not loaded, OOM,
  // permission denied) and continuing just burns time silently.
  const consecutiveFailureBail = 3;
  var consecutiveFailures = 0;

  for (var i = 0; i < photos.length; i++) {
    final photo = photos[i];
    debugPrint('Ingest: detecting faces in photo ${i + 1}/${photos.length}');

    try {
      final detections = await embedder.detectAll(
        photo.filePath,
        photo.uid,
        thumbnailDir,
      );

      // Persist face detections to ObjectBox
      for (final det in detections) {
        final faceEntity = FaceDetectionEntity(
          uid: det.faceId,
          detectionScore: det.detectionScore,
          thumbnailPath: det.thumbnailPath,
          embedding: det.embedding,
        );
        faceEntity.boundingBox = det.boundingBox;
        faceEntity.photo.targetId = photo.obxId;
        store.putFaceDetection(faceEntity);
      }

      allDetections.addAll(detections);
      consecutiveFailures = 0;
    } on FileSystemException catch (e, s) {
      // Corrupt / unreadable photo. One-off, log and skip — caregiver will
      // see the missing photo in the review payload.
      debugPrint('Ingest: filesystem error on photo ${i + 1} (${photo.filePath}): $e\n$s');
      consecutiveFailures += 1;
    } on FormatException catch (e, s) {
      // Image bytes parsed but didn't match what the detector wanted (HEIC
      // payload, weird colorspace). Skip this one.
      debugPrint('Ingest: format error on photo ${i + 1} (${photo.filePath}): $e\n$s');
      consecutiveFailures += 1;
    } catch (e, s) {
      // Unknown failure — could be a per-photo bug or a stuck detector.
      // Log with full stack so the cause is visible upstream.
      debugPrint('Ingest: detector error on photo ${i + 1} (${photo.filePath}): $e\n$s');
      consecutiveFailures += 1;
    }

    if (consecutiveFailures >= consecutiveFailureBail) {
      throw StateError(
        'Ingest aborted after $consecutiveFailures consecutive detector '
        'failures (last photo: ${photo.filePath}). The face detector is '
        'likely wedged — restart the app or reload the model.',
      );
    }
  }

  debugPrint('Ingest: ${allDetections.length} faces detected');

  if (allDetections.isEmpty) {
    return IngestResult(
      sessionId: sessionId,
      photoCount: photos.length,
      clusters: [],
      mergeHints: [],
      clusterCandidates: {},
      photoIds: photos.map((p) => p.uid).toList(),
    );
  }

  // Step 3: Search HNSW for matches on each face
  final clusterCandidates = <String, List<FaceCandidate>>{};
  final autoAssigned = <String>{};   // face IDs auto-assigned to a person

  // Resolve all matches outside the txn (HNSW search opens its own queries);
  // then commit the auto-assigns in one batch.
  //
  // Co-occurrence penalty: when a (photoId, personId) pair is already claimed
  // by an earlier auto-assign, a second face from the same photo matching
  // the same person gets its score penalised. A person cannot appear twice in
  // one photo, so the second hit is almost certainly a look-alike (sibling,
  // twin) rather than the same individual. The penalty drops the effective
  // score below autoAssignHigh, routing the face to the cluster review.
  const coOccurrencePenalty = 0.15;
  final autoAssignedByPhoto = <(String, String)>{};
  final autoAssignTargets = <(FaceDetectionEntity, PersonEntity)>[];
  for (final det in allDetections) {
    final candidates = searchByVector(store, det.embedding, topK: 3);
    if (candidates.isEmpty) continue;
    final best = candidates.first;
    final alreadyClaimed =
        autoAssignedByPhoto.contains((det.photoId, best.personId));
    final effectiveScore =
        alreadyClaimed ? best.score - coOccurrencePenalty : best.score;
    if (effectiveScore < autoAssignHigh) continue;
    final faceEntity = store.getFaceByUid(det.faceId);
    final person = store.getPersonByUid(best.personId);
    if (faceEntity == null || person == null) continue;
    autoAssignedByPhoto.add((det.photoId, best.personId));
    autoAssignTargets.add((faceEntity, person));
    autoAssigned.add(det.faceId);
  }
  if (autoAssignTargets.isNotEmpty) {
    store.store.runInTransaction(TxMode.write, () {
      for (final (face, person) in autoAssignTargets) {
        face.person.targetId = person.obxId;
        store.putFaceDetection(face);
      }
    });
  }

  debugPrint('Ingest: ${autoAssigned.length} faces auto-assigned');

  // Step 4: Cluster remaining unassigned faces
  final unassigned = allDetections
      .where((d) => !autoAssigned.contains(d.faceId))
      .toList();

  List<Cluster> clusters;
  if (unassigned.isEmpty) {
    clusters = [];
  } else {
    clusters = dbscanWithCoOccurrence(unassigned, photoDates: photoDates);
    // Repair transitive co-occurrence violations: DBSCAN can merge siblings
    // through a cross-photo neighbor even though same-photo pairs are forced
    // apart. Any cluster that still contains two faces from the same photo is
    // split here before the caregiver sees anything.
    clusters = repairCoOccurrenceViolations(clusters, unassigned,
        photoDates: photoDates);
  }

  debugPrint('Ingest: ${clusters.length} clusters after DBSCAN + repair');

  // facePhotos is used in both the auto-merge block and proposeMerges (for
  // the co-occurrence discount), so it's hoisted to this scope.
  final facePhotos = <String, String>{
    for (final d in unassigned) d.faceId: d.photoId,
  };

  // Auto-merge very-high-similarity clusters (centroid cosine >= 0.98). DBSCAN
  // occasionally over-segments when a single person has slightly different
  // poses across photos; pairs above this bar are essentially guaranteed to
  // be the same person, and asking the caregiver to tap Group on each one is
  // friction with no upside. validateMerge still gates against pairs that
  // share a photo (i.e. two real people in one shot).
  if (clusters.length >= 2) {
    final faceEmbeddings = <String, List<double>>{
      for (final d in unassigned) d.faceId: d.embedding,
    };
    final faceThumbnails = <String, String>{
      for (final d in unassigned) d.faceId: d.thumbnailPath,
    };

    const autoMergeThreshold = 0.98;
    var changed = true;
    var passes = 0;
    while (changed && clusters.length >= 2) {
      changed = false;
      passes += 1;
      outer:
      for (var i = 0; i < clusters.length; i++) {
        for (var j = i + 1; j < clusters.length; j++) {
          final similarity = vec.dot(clusters[i].centroid, clusters[j].centroid);
          if (similarity < autoMergeThreshold) continue;
          if (validateMerge(clusters[i], clusters[j], facePhotos) != null) {
            continue;
          }
          final merged = mergeClusterPair(
            clusters[i],
            clusters[j],
            faceEmbeddings: faceEmbeddings,
            faceThumbnails: faceThumbnails,
            facePhotos: facePhotos,
            photoDates: photoDates,
          );
          clusters[i] = merged;
          clusters.removeAt(j);
          changed = true;
          debugPrint(
            'Ingest: auto-merged clusters at ${similarity.toStringAsFixed(3)} '
            'cosine (pass $passes)',
          );
          break outer;
        }
      }
    }
    debugPrint('Ingest: ${clusters.length} clusters after auto-merge');
  }

  // Step 5: Find candidates for each cluster centroid
  for (final cluster in clusters) {
    final candidates = searchByVector(store, cluster.centroid, topK: 3);
    if (candidates.isNotEmpty) {
      clusterCandidates[cluster.clusterId] = candidates;
    }
  }

  // Step 6: Propose merge hints (co-occurrence discount applied inside)
  final mergeHints = proposeMerges(clusters, facePhotos: facePhotos);

  return IngestResult(
    sessionId: sessionId,
    photoCount: photos.length,
    clusters: clusters,
    mergeHints: mergeHints,
    clusterCandidates: clusterCandidates,
    photoIds: photos.map((p) => p.uid).toList(),
    autoAssignedFaceCount: autoAssigned.length,
  );
}

/// Apply caregiver labels to clusters after review.
///
/// Creates new people for "new person" labels, assigns faces to people,
/// and discards skipped clusters.
Future<void> applyClusterLabels(
  ZekraStore store,
  List<Cluster> clusters,
  Map<String, ClusterLabel> labels,
  List<List<String>> merges,
  List<DetectedFace> detections,
) async {
  const uuid = Uuid();

  // Apply merges first (modifies cluster list)
  final detectionMaps = detections.map((d) => d.toJson()).toList();
  final mergedClusters = merges.isEmpty
      ? clusters
      : applyMerges(clusters, merges, detectionMaps);

  for (final cluster in mergedClusters) {
    final label = labels[cluster.clusterId];
    if (label == null || label is SkipLabel) continue;

    store.store.runInTransaction(TxMode.write, () {
      String personUid;

      if (label is ExistingPersonLabel) {
        personUid = label.personUid;
      } else if (label is NewPersonLabel) {
        personUid = 'p_${uuid.v4().substring(0, 12)}';
        final person = PersonEntity(
          uid: personUid,
          name: label.name,
          gender: label.gender,
        );
        store.putPerson(person);

        if (label.relationRole != null) {
          final self = store.selfPerson();
          if (self != null) {
            final (fromUid, toUid, type) = RelationRole.canonicalize(
              selfUid: self.uid,
              relativeUid: personUid,
              role: label.relationRole!,
            );
            store.writeRelationship(fromUid, toUid, type);
          }
        }
      } else {
        return;
      }

      final person = store.getPersonByUid(personUid);
      if (person == null) return;

      for (final faceId in cluster.faceIds) {
        final face = store.getFaceByUid(faceId);
        if (face != null) {
          face.person.targetId = person.obxId;
          store.putFaceDetection(face);
        }
      }
    });
  }
}

Future<String> _thumbnailDirectory() async {
  final dir = await getApplicationDocumentsDirectory();
  final thumbDir = '${dir.path}/zekra-thumbnails';
  final d = Directory(thumbDir);
  if (!d.existsSync()) d.createSync(recursive: true);
  return thumbDir;
}

Future<String> _photoDirectory() async {
  final dir = await getApplicationDocumentsDirectory();
  final photoDir = '${dir.path}/zekra-photos';
  final d = Directory(photoDir);
  if (!d.existsSync()) d.createSync(recursive: true);
  return photoDir;
}

/// Copies a picker-cache file into the app-private photo dir and returns the
/// stable path. The image_picker plugin writes to a system temp cache the OS
/// can evict at any time — without this copy, `Image.file(...)` in the
/// patient memories view silently `FileSystemException`s after restart. The
/// original extension is preserved when present so HEIC stays HEIC.
Future<String> _persistPickedPhoto(
  String sourcePath,
  String photoUid,
  String photoDir,
) async {
  final dotIndex = sourcePath.lastIndexOf('.');
  final extension = dotIndex >= 0 && dotIndex > sourcePath.lastIndexOf('/')
      ? sourcePath.substring(dotIndex)
      : '.jpg';
  final destPath = '$photoDir/$photoUid$extension';
  await File(sourcePath).copy(destPath);
  return destPath;
}
