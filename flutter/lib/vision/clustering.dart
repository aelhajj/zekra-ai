import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'face_embedder.dart';
import 'math_utils.dart' as vec;

const defaultEps = 0.45;
const defaultMinSamples = 2;
const defaultMergeMinCosine = 0.45;
const defaultTemporalBonus = 0.15;
const temporalGapYears = 2;
// Per shared photo, how much to subtract from the merge score. Two faces
// co-occurring in a photo are definitionally different people, so each shared
// photo is evidence against the clusters being the same individual.
const defaultCoOccurrencePenalty = 0.20;

class Cluster {
  final String clusterId;
  final List<String> faceIds;
  final List<double> centroid;
  final List<String> representativeThumbnails;
  /// (earliest, latest) ISO date strings.
  final (String, String)? dateRange;

  const Cluster({
    required this.clusterId,
    required this.faceIds,
    required this.centroid,
    required this.representativeThumbnails,
    this.dateRange,
  });

  Map<String, dynamic> toJson() => {
    'cluster_id': clusterId,
    'face_ids': faceIds,
    'centroid': centroid,
    'representative_thumbnails': representativeThumbnails,
    'date_range': dateRange != null ? [dateRange!.$1, dateRange!.$2] : null,
  };

  factory Cluster.fromJson(Map<String, dynamic> json) {
    final dr = json['date_range'] as List?;
    return Cluster(
      clusterId: json['cluster_id'] as String,
      faceIds: (json['face_ids'] as List).cast<String>(),
      centroid: (json['centroid'] as List).cast<double>(),
      representativeThumbnails: (json['representative_thumbnails'] as List).cast<String>(),
      dateRange: dr != null ? (dr[0] as String, dr[1] as String) : null,
    );
  }
}

class MergeHint {
  final String clusterAId;
  final String clusterBId;
  final double score;
  final String reason;

  const MergeHint({
    required this.clusterAId,
    required this.clusterBId,
    required this.score,
    this.reason = 'centroid_similarity',
  });

  Map<String, dynamic> toJson() => {
    'cluster_a_id': clusterAId,
    'cluster_b_id': clusterBId,
    'score': score,
    'reason': reason,
  };
}

/// DBSCAN with a co-occurrence constraint: faces from the same photo are
/// forced apart (distance 2.0) so they can never land in one cluster. Noise
/// points are promoted to singleton clusters.
List<Cluster> dbscanWithCoOccurrence(
  List<DetectedFace> detections, {
  Map<String, String?> photoDates = const {},
  double eps = defaultEps,
  int minSamples = defaultMinSamples,
  int representativeCount = 3,
}) {
  if (detections.isEmpty) return [];

  final n = detections.length;
  final embeddings = detections.map((d) => d.embedding).toList();

  final normalized = embeddings.map(vec.l2Normalize).toList();

  final distanceMatrix = List.generate(n, (_) => List.filled(n, 0.0));
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      final similarity = vec.dot(normalized[i], normalized[j]);
      final distance = 1.0 - similarity;
      distanceMatrix[i][j] = distance;
      distanceMatrix[j][i] = distance;
    }
  }

  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      if (detections[i].photoId == detections[j].photoId) {
        distanceMatrix[i][j] = 2.0;
        distanceMatrix[j][i] = 2.0;
      }
    }
  }

  final labels = _dbscan(distanceMatrix, eps: eps, minSamples: minSamples);

  return _labelsToClusters(
    detections: detections,
    normalized: normalized,
    labels: labels,
    photoDates: photoDates,
    representativeCount: representativeCount,
  );
}

/// Returns a label per point: ≥0 for cluster ID, -1 for noise.
List<int> _dbscan(
  List<List<double>> distanceMatrix, {
  required double eps,
  required int minSamples,
}) {
  final n = distanceMatrix.length;
  final labels = List.filled(n, -1);
  var clusterId = 0;

  List<int> regionQuery(int p) {
    final neighbors = <int>[];
    for (var q = 0; q < n; q++) {
      if (distanceMatrix[p][q] <= eps) neighbors.add(q);
    }
    return neighbors;
  }

  final visited = List.filled(n, false);

  for (var i = 0; i < n; i++) {
    if (visited[i]) continue;
    visited[i] = true;

    final neighbors = regionQuery(i);
    if (neighbors.length < minSamples) {
      labels[i] = -1;
      continue;
    }

    labels[i] = clusterId;
    final seeds = neighbors.toList();
    // Mirror set for O(1) membership — seeds list grows quadratically in the
    // worst case so a linear `contains` per neighbor is N² overall.
    final seedSet = <int>{...seeds};
    var j = 0;
    while (j < seeds.length) {
      final q = seeds[j];
      if (!visited[q]) {
        visited[q] = true;
        final qNeighbors = regionQuery(q);
        if (qNeighbors.length >= minSamples) {
          for (final r in qNeighbors) {
            if (seedSet.add(r)) seeds.add(r);
          }
        }
      }
      if (labels[q] == -1) labels[q] = clusterId;
      j++;
    }

    clusterId++;
  }

  return labels;
}

List<Cluster> _labelsToClusters({
  required List<DetectedFace> detections,
  required List<List<double>> normalized,
  required List<int> labels,
  required Map<String, String?> photoDates,
  required int representativeCount,
}) {
  final clusters = <Cluster>[];

  final uniqueLabels = labels.where((l) => l >= 0).toSet().toList()..sort();
  for (final label in uniqueLabels) {
    final memberIndices = <int>[];
    for (var i = 0; i < labels.length; i++) {
      if (labels[i] == label) memberIndices.add(i);
    }
    clusters.add(_buildCluster(
      memberIndices: memberIndices,
      detections: detections,
      normalized: normalized,
      photoDates: photoDates,
      representativeCount: representativeCount,
    ));
  }

  for (var i = 0; i < labels.length; i++) {
    if (labels[i] == -1) {
      clusters.add(_buildCluster(
        memberIndices: [i],
        detections: detections,
        normalized: normalized,
        photoDates: photoDates,
        representativeCount: representativeCount,
      ));
    }
  }

  return clusters;
}

Cluster _buildCluster({
  required List<int> memberIndices,
  required List<DetectedFace> detections,
  required List<List<double>> normalized,
  required Map<String, String?> photoDates,
  required int representativeCount,
}) {
  if (memberIndices.isEmpty) {
    throw StateError('cannot build cluster from empty memberIndices');
  }
  const uuid = Uuid();

  final dim = normalized[0].length;
  final mean = List.filled(dim, 0.0);
  for (final idx in memberIndices) {
    for (var d = 0; d < dim; d++) {
      mean[d] += normalized[idx][d];
    }
  }
  for (var d = 0; d < dim; d++) {
    mean[d] /= memberIndices.length;
  }
  final centroid = vec.l2Normalize(mean);

  final distances = memberIndices.map((idx) => 1.0 - vec.dot(normalized[idx], centroid)).toList();
  final sortedLocalIndices = List.generate(memberIndices.length, (i) => i)
    ..sort((a, b) => distances[a].compareTo(distances[b]));
  final representatives = sortedLocalIndices
      .take(representativeCount)
      .map((i) => detections[memberIndices[i]].thumbnailPath)
      .toList();

  final faceIds = memberIndices.map((i) => detections[i].faceId).toList();

  final memberDates = <String>[];
  for (final idx in memberIndices) {
    final date = photoDates[detections[idx].photoId];
    if (date != null) memberDates.add(date);
  }
  memberDates.sort();
  final dateRange = memberDates.isNotEmpty
      ? (memberDates.first, memberDates.last)
      : null;

  return Cluster(
    clusterId: 'cl_${uuid.v4().substring(0, 12)}',
    faceIds: faceIds,
    centroid: centroid,
    representativeThumbnails: representatives,
    dateRange: dateRange,
  );
}

/// Suggest cluster pairs that might represent the same person across ages.
///
/// [facePhotos] maps faceId → photoId. When two clusters share one or more
/// photos, their faces co-occurred in the same shot — they are definitionally
/// different people. Each shared photo subtracts [coOccurrencePenalty] from
/// the merge score; if the penalised score falls below [minCosine] the hint
/// is suppressed entirely.
List<MergeHint> proposeMerges(
  List<Cluster> clusters, {
  double minCosine = defaultMergeMinCosine,
  double temporalBonus = defaultTemporalBonus,
  double coOccurrencePenalty = defaultCoOccurrencePenalty,
  Map<String, String> facePhotos = const {},
  int topN = 10,
}) {
  if (clusters.length < 2) return [];

  // Pre-compute photo sets per cluster once — O(total faces) not O(n²·faces).
  final clusterPhotoSets = {
    for (final c in clusters)
      c.clusterId: c.faceIds
          .map((f) => facePhotos[f])
          .whereType<String>()
          .toSet(),
  };

  final hints = <MergeHint>[];

  for (var i = 0; i < clusters.length; i++) {
    for (var j = i + 1; j < clusters.length; j++) {
      final similarity = vec.dot(clusters[i].centroid, clusters[j].centroid);
      if (similarity < minCosine) continue;

      var score = similarity;
      var reason = 'centroid_similarity';

      // Co-occurrence discount: each shared photo is evidence these are
      // different people (siblings, parent/child) not the same person.
      final sharedPhotoCount = clusterPhotoSets[clusters[i].clusterId]!
          .intersection(clusterPhotoSets[clusters[j].clusterId]!)
          .length;
      if (sharedPhotoCount > 0) {
        score -= coOccurrencePenalty * sharedPhotoCount;
        reason = 'centroid_similarity-co_occurrence($sharedPhotoCount)';
        if (score < minCosine) continue;
      }

      if (_hasTemporalGap(clusters[i].dateRange, clusters[j].dateRange)) {
        score += temporalBonus;
        reason = '$reason+temporal_gap';
      }

      hints.add(MergeHint(
        clusterAId: clusters[i].clusterId,
        clusterBId: clusters[j].clusterId,
        score: score,
        reason: reason,
      ));
    }
  }

  hints.sort((a, b) => b.score.compareTo(a.score));
  return hints.take(topN).toList();
}

/// Returns an error message if merging would violate co-occurrence, else null.
String? validateMerge(
  Cluster clusterA,
  Cluster clusterB,
  Map<String, String> facePhotos,
) {
  final photosA = clusterA.faceIds.map((fid) => facePhotos[fid]).whereType<String>().toSet();
  final photosB = clusterB.faceIds.map((fid) => facePhotos[fid]).whereType<String>().toSet();
  final overlap = photosA.intersection(photosB);
  if (overlap.isNotEmpty) {
    return 'Cannot merge ${clusterA.clusterId} and ${clusterB.clusterId}: '
        'clusters share photo(s) $overlap';
  }
  return null;
}

Cluster mergeClusterPair(
  Cluster clusterA,
  Cluster clusterB, {
  required Map<String, List<double>> faceEmbeddings,
  required Map<String, String> faceThumbnails,
  required Map<String, String> facePhotos,
  Map<String, String?> photoDates = const {},
  int representativeCount = 3,
}) {
  final combinedFaceIds = [...clusterA.faceIds, ...clusterB.faceIds];

  final embeddings = combinedFaceIds
      .where((fid) => faceEmbeddings.containsKey(fid))
      .map((fid) => vec.l2Normalize(faceEmbeddings[fid]!))
      .toList();

  if (embeddings.isEmpty) {
    throw StateError(
      'cannot merge clusters ${clusterA.clusterId} + ${clusterB.clusterId}: '
      'no embeddings supplied for either side',
    );
  }
  final dim = embeddings.first.length;
  final mean = List.filled(dim, 0.0);
  for (final emb in embeddings) {
    for (var d = 0; d < dim; d++) {
      mean[d] += emb[d];
    }
  }
  for (var d = 0; d < dim; d++) {
    mean[d] /= embeddings.length;
  }
  final centroid = vec.l2Normalize(mean);

  final faceIdsWithEmbeddings = combinedFaceIds
      .where((fid) => faceEmbeddings.containsKey(fid))
      .toList();
  final distances = faceIdsWithEmbeddings
      .map((fid) => 1.0 - vec.dot(vec.l2Normalize(faceEmbeddings[fid]!), centroid))
      .toList();
  final sortedIndices = List.generate(faceIdsWithEmbeddings.length, (i) => i)
    ..sort((a, b) => distances[a].compareTo(distances[b]));
  final representatives = sortedIndices
      .take(representativeCount)
      .map((i) => faceThumbnails[faceIdsWithEmbeddings[i]] ?? '')
      .where((t) => t.isNotEmpty)
      .toList();

  final memberDates = <String>[];
  for (final fid in combinedFaceIds) {
    final photoId = facePhotos[fid];
    if (photoId != null) {
      final date = photoDates[photoId];
      if (date != null) memberDates.add(date);
    }
  }
  memberDates.sort();
  final dateRange = memberDates.isNotEmpty
      ? (memberDates.first, memberDates.last)
      : null;

  return Cluster(
    clusterId: clusterA.clusterId,
    faceIds: combinedFaceIds,
    centroid: centroid,
    representativeThumbnails: representatives,
    dateRange: dateRange,
  );
}

/// Walk transitive `absorbed → surviving` redirects to a stable id.
String resolveRoot(String from, Map<String, String> redirect) {
  var current = from;
  while (redirect.containsKey(current)) {
    current = redirect[current]!;
  }
  return current;
}

/// Flat redirect map with transitive chains pre-resolved. Every absorbed id
/// points directly at its final surviving root.
Map<String, String> buildRedirectMap(List<List<String>> mergePairs) {
  final redirect = <String, String>{};
  for (final pair in mergePairs) {
    final surviving = resolveRoot(pair[0], redirect);
    final absorbed = resolveRoot(pair[1], redirect);
    if (surviving == absorbed) continue;
    redirect[absorbed] = surviving;
  }
  for (final key in redirect.keys.toList()) {
    redirect[key] = resolveRoot(key, redirect);
  }
  return redirect;
}

/// Each merge pair is `[survivingId, absorbedId]`. Transitive chains resolved.
List<Cluster> applyMerges(
  List<Cluster> clusters,
  List<List<String>> mergePairs,
  List<Map<String, dynamic>> detections,
) {
  if (mergePairs.isEmpty) return clusters;

  final faceEmbeddings = <String, List<double>>{};
  final faceThumbnails = <String, String>{};
  final facePhotos = <String, String>{};
  for (final det in detections) {
    final fid = det['face_id'] as String;
    faceEmbeddings[fid] = (det['embedding'] as List).cast<double>();
    faceThumbnails[fid] = det['thumbnail_path'] as String? ?? '';
    facePhotos[fid] = det['photo_id'] as String? ?? '';
  }

  final clusterMap = {for (final c in clusters) c.clusterId: c};
  final redirect = <String, String>{};

  for (final pair in mergePairs) {
    final survivingId = resolveRoot(pair[0], redirect);
    final absorbedId = resolveRoot(pair[1], redirect);

    if (survivingId == absorbedId) continue;

    final surviving = clusterMap[survivingId];
    final absorbed = clusterMap[absorbedId];
    if (surviving == null || absorbed == null) continue;

    final error = validateMerge(surviving, absorbed, facePhotos);
    if (error != null) throw StateError(error);

    final merged = mergeClusterPair(
      surviving,
      absorbed,
      faceEmbeddings: faceEmbeddings,
      faceThumbnails: faceThumbnails,
      facePhotos: facePhotos,
    );
    clusterMap[survivingId] = merged;
    clusterMap.remove(absorbedId);
    redirect[absorbedId] = survivingId;
  }

  return clusterMap.values.toList();
}

/// Post-DBSCAN repair: scan every cluster for co-occurrence violations — two
/// faces from the same photo in the same cluster. When found, split the cluster
/// using greedy graph-coloring so no sub-cluster contains two same-photo faces.
///
/// For the common sibling case (2 people, N shared photos), this always produces
/// exactly 2 sub-clusters regardless of how DBSCAN's transitive expansion merged
/// them.
List<Cluster> repairCoOccurrenceViolations(
  List<Cluster> clusters,
  List<DetectedFace> detections, {
  Map<String, String?> photoDates = const {},
  int representativeCount = 3,
}) {
  final faceById = {for (final d in detections) d.faceId: d};
  final result = <Cluster>[];
  for (final cluster in clusters) {
    result.addAll(
      _splitOnCoOccurrence(cluster, faceById,
          photoDates: photoDates, representativeCount: representativeCount),
    );
  }
  return result;
}

/// Greedy graph-coloring split: assign each face to the first bin that does not
/// already contain a face from the same photo. Faces without a known photoId
/// go into bin 0. Returns the original cluster unchanged if no violation exists.
List<Cluster> _splitOnCoOccurrence(
  Cluster cluster,
  Map<String, DetectedFace> faceById, {
  required Map<String, String?> photoDates,
  required int representativeCount,
}) {
  // Build photoId → [faceIds] within this cluster.
  final photoFaces = <String, List<String>>{};
  for (final fid in cluster.faceIds) {
    final face = faceById[fid];
    if (face == null) continue;
    photoFaces.putIfAbsent(face.photoId, () => []).add(fid);
  }

  final maxPerPhoto =
      photoFaces.values.fold(0, (m, v) => v.length > m ? v.length : m);
  if (maxPerPhoto <= 1) return [cluster]; // no violation — nothing to do

  // Greedy coloring: for each face, assign to the first bin with no
  // same-photo conflict. Bins grow dynamically.
  final bins = <List<String>>[];
  final facebin = <String, int>{};

  for (final fid in cluster.faceIds) {
    final face = faceById[fid];
    final photoId = face?.photoId;
    // Find the first bin that has no face from this photo.
    var placed = false;
    for (var b = 0; b < bins.length; b++) {
      final conflict = photoId != null &&
          bins[b].any((f) => faceById[f]?.photoId == photoId);
      if (!conflict) {
        bins[b].add(fid);
        facebin[fid] = b;
        placed = true;
        break;
      }
    }
    if (!placed) {
      facebin[fid] = bins.length;
      bins.add([fid]);
    }
  }

  if (bins.length == 1) return [cluster];

  debugPrint(
    'repairCoOccurrenceViolations: split cluster ${cluster.clusterId} '
    'into ${bins.length} sub-clusters (${cluster.faceIds.length} faces, '
    'max $maxPerPhoto faces/photo)',
  );

  const uuid = Uuid();
  return bins.map((binFaceIds) {
    final members =
        binFaceIds.map((f) => faceById[f]).whereType<DetectedFace>().toList();
    final normalized = members.map((d) => vec.l2Normalize(d.embedding)).toList();

    final dim = normalized.isNotEmpty ? normalized.first.length : 0;
    final mean = List.filled(dim, 0.0);
    for (final n in normalized) {
      for (var d = 0; d < dim; d++) {
        mean[d] += n[d];
      }
    }
    if (normalized.isNotEmpty) {
      for (var d = 0; d < dim; d++) {
        mean[d] /= normalized.length;
      }
    }
    final centroid = dim > 0 ? vec.l2Normalize(mean) : mean;

    final distances =
        normalized.map((n) => 1.0 - vec.dot(n, centroid)).toList();
    final sortedIdx = List.generate(members.length, (i) => i)
      ..sort((a, b) => distances[a].compareTo(distances[b]));
    final representatives = sortedIdx
        .take(representativeCount)
        .map((i) => members[i].thumbnailPath)
        .toList();

    final memberDates = <String>[];
    for (final d in members) {
      final date = photoDates[d.photoId];
      if (date != null) memberDates.add(date);
    }
    memberDates.sort();

    return Cluster(
      clusterId: 'cl_${uuid.v4().substring(0, 12)}',
      faceIds: binFaceIds,
      centroid: centroid,
      representativeThumbnails: representatives,
      dateRange: memberDates.isNotEmpty
          ? (memberDates.first, memberDates.last)
          : null,
    );
  }).toList();
}

/// Caregiver-driven split: peel [faceIdsToSplit] off [cluster] into a new
/// cluster, recomputing both centroids from [faceEmbeddings].
///
/// Returns `(trimmed, newCluster)`. Throws if either side would be empty or
/// if [faceIdsToSplit] contains IDs not in [cluster].
(Cluster, Cluster) splitCluster(
  Cluster cluster,
  Set<String> faceIdsToSplit, {
  required Map<String, List<double>> faceEmbeddings,
  required Map<String, String> faceThumbnails,
  Map<String, String> facePhotos = const {},
  Map<String, String?> photoDates = const {},
  int representativeCount = 3,
}) {
  final unknown = faceIdsToSplit.difference(cluster.faceIds.toSet());
  if (unknown.isNotEmpty) {
    throw ArgumentError('splitCluster: face IDs not in cluster: $unknown');
  }
  final remainingIds =
      cluster.faceIds.where((f) => !faceIdsToSplit.contains(f)).toList();
  final splitIds = cluster.faceIds.where(faceIdsToSplit.contains).toList();
  if (remainingIds.isEmpty || splitIds.isEmpty) {
    throw ArgumentError(
        'splitCluster: split must leave at least one face on each side');
  }
  return (_buildHalf(remainingIds, faceEmbeddings, faceThumbnails, facePhotos,
      photoDates, representativeCount, cluster.clusterId), _buildHalf(splitIds, faceEmbeddings, faceThumbnails, facePhotos,
      photoDates, representativeCount, null));
}

Cluster _buildHalf(
  List<String> faceIds,
  Map<String, List<double>> faceEmbeddings,
  Map<String, String> faceThumbnails,
  Map<String, String> facePhotos,
  Map<String, String?> photoDates,
  int representativeCount,
  String? reuseClusterId,
) {
  const uuid = Uuid();
  final embeddings = faceIds
      .where(faceEmbeddings.containsKey)
      .map((f) => vec.l2Normalize(faceEmbeddings[f]!))
      .toList();

  final dim = embeddings.isNotEmpty ? embeddings.first.length : 0;
  final mean = List.filled(dim, 0.0);
  for (final e in embeddings) {
    for (var d = 0; d < dim; d++) {
      mean[d] += e[d];
    }
  }
  if (embeddings.isNotEmpty) {
    for (var d = 0; d < dim; d++) {
      mean[d] /= embeddings.length;
    }
  }
  final centroid = dim > 0 ? vec.l2Normalize(mean) : mean;

  final faceIdsWithEmb =
      faceIds.where(faceEmbeddings.containsKey).toList();
  final distances = faceIdsWithEmb
      .map((f) => 1.0 - vec.dot(vec.l2Normalize(faceEmbeddings[f]!), centroid))
      .toList();
  final sortedIndices = List.generate(faceIdsWithEmb.length, (i) => i)
    ..sort((a, b) => distances[a].compareTo(distances[b]));
  final representatives = sortedIndices
      .take(representativeCount)
      .map((i) => faceThumbnails[faceIdsWithEmb[i]] ?? '')
      .where((t) => t.isNotEmpty)
      .toList();

  final memberDates = <String>[];
  for (final fid in faceIds) {
    final photoId = facePhotos[fid];
    if (photoId != null) {
      final date = photoDates[photoId];
      if (date != null) memberDates.add(date);
    }
  }
  memberDates.sort();

  return Cluster(
    clusterId: reuseClusterId ?? 'cl_${uuid.v4().substring(0, 12)}',
    faceIds: faceIds,
    centroid: centroid,
    representativeThumbnails: representatives,
    dateRange:
        memberDates.isNotEmpty ? (memberDates.first, memberDates.last) : null,
  );
}

bool _hasTemporalGap(
  (String, String)? rangeA,
  (String, String)? rangeB,
) {
  if (rangeA == null || rangeB == null) return false;

  final aEnd = DateTime.tryParse(rangeA.$2);
  final bStart = DateTime.tryParse(rangeB.$1);
  final bEnd = DateTime.tryParse(rangeB.$2);
  final aStart = DateTime.tryParse(rangeA.$1);
  if (aEnd == null || bStart == null || bEnd == null || aStart == null) return false;

  final (earlier, later) = aEnd.isBefore(bEnd)
      ? ((aStart, aEnd), (bStart, bEnd))
      : ((bStart, bEnd), (aStart, aEnd));

  if (earlier.$2.isAfter(later.$1) || earlier.$2.isAtSameMomentAs(later.$1)) return false;

  final gapDays = later.$1.difference(earlier.$2).inDays;
  return gapDays >= temporalGapYears * 365;
}
