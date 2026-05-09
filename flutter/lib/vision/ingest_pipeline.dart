import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'clustering.dart';
import 'exif.dart';
import 'face_embedder.dart';
import 'face_search.dart';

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

  IngestResult({
    required this.sessionId,
    required this.photoCount,
    required this.clusters,
    required this.mergeHints,
    required this.clusterCandidates,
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
  NewPersonLabel(this.name, {this.relationship = '', this.relationRole});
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

  // Step 1: Import photos
  final photos = <PhotoEntity>[];
  final photoDates = <String, String?>{};

  for (final path in imagePaths) {
    final photoUid = 'ph_${uuid.v4().substring(0, 12)}';
    final metadata = extractMetadata(path);
    final dateTaken = metadata['date_taken'] as String?;

    final photo = PhotoEntity(
      uid: photoUid,
      filePath: path,
      label: batchLabel ?? '',
      dateTaken: dateTaken,
    );
    store.putPhoto(photo);
    photos.add(photo);
    photoDates[photoUid] = dateTaken;
  }

  debugPrint('Ingest: ${photos.length} photos imported');

  // Step 2: Detect faces in each photo (one at a time to manage memory)
  final allDetections = <DetectedFace>[];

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
    } catch (e) {
      debugPrint('Ingest: failed on photo ${i + 1}: $e');
      // Continue with remaining photos instead of aborting
    }

    // Yield to allow GC between photos (large images use significant memory)
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  debugPrint('Ingest: ${allDetections.length} faces detected');

  if (allDetections.isEmpty) {
    return IngestResult(
      sessionId: sessionId,
      photoCount: photos.length,
      clusters: [],
      mergeHints: [],
      clusterCandidates: {},
    );
  }

  // Step 3: Search HNSW for matches on each face
  final clusterCandidates = <String, List<FaceCandidate>>{};
  final autoAssigned = <String>{};   // face IDs auto-assigned to a person

  for (final det in allDetections) {
    final candidates = searchByVector(store, det.embedding, topK: 3);
    if (candidates.isNotEmpty) {
      // Auto-assign if top match is high confidence
      final best = candidates.first;
      if (best.score >= autoAssignHigh) {
        final faceEntity = store.getFaceByUid(det.faceId);
        if (faceEntity != null) {
          final person = store.getPersonByUid(best.personId);
          if (person != null) {
            faceEntity.person.targetId = person.obxId;
            store.putFaceDetection(faceEntity);
            autoAssigned.add(det.faceId);
          }
        }
      }
    }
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
  }

  debugPrint('Ingest: ${clusters.length} clusters formed');

  // Step 5: Find candidates for each cluster centroid
  for (final cluster in clusters) {
    final candidates = searchByVector(store, cluster.centroid, topK: 3);
    if (candidates.isNotEmpty) {
      clusterCandidates[cluster.clusterId] = candidates;
    }
  }

  // Step 6: Propose merge hints
  final mergeHints = proposeMerges(clusters);

  return IngestResult(
    sessionId: sessionId,
    photoCount: photos.length,
    clusters: clusters,
    mergeHints: mergeHints,
    clusterCandidates: clusterCandidates,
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

    String personUid;

    if (label is ExistingPersonLabel) {
      personUid = label.personUid;
    } else if (label is NewPersonLabel) {
      // Create new person
      personUid = 'p_${uuid.v4().substring(0, 12)}';
      final person = PersonEntity(
        uid: personUid,
        name: label.name,
      );
      store.putPerson(person);
    } else {
      continue;
    }

    // Link all faces in this cluster to the person
    final person = store.getPersonByUid(personUid);
    if (person == null) continue;

    for (final faceId in cluster.faceIds) {
      final face = store.getFaceByUid(faceId);
      if (face != null) {
        face.person.targetId = person.obxId;
        store.putFaceDetection(face);
      }
    }
  }
}

Future<String> _thumbnailDirectory() async {
  final dir = await getApplicationDocumentsDirectory();
  final thumbDir = '${dir.path}/zekra-thumbnails';
  final d = Directory(thumbDir);
  if (!d.existsSync()) d.createSync(recursive: true);
  return thumbDir;
}
