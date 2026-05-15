import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../../models/relation_types.dart';
import '../../vision/clustering.dart';
import '../../vision/exif.dart';
import '../../vision/face_embedder.dart';
import '../../vision/face_search.dart';
import '../../vision/ingest_pipeline.dart';
import '../../vision/relations.dart';
import '../shared/photo_source_picker.dart';
import '../shared/theme.dart';
import 'memories_screen.dart';

// ─── FSM states ─────────────────────────────────────────────────────────────

sealed class IngestState {}

class IngestIdle extends IngestState {}

class IngestUploading extends IngestState {
  final int photoCount;
  final String statusMessage;
  IngestUploading({required this.photoCount, this.statusMessage = 'Processing photos...'});
}

class IngestReview extends IngestState {
  final IngestResult result;
  final List<DetectedFace> detections;
  IngestReview({required this.result, required this.detections});
}

class IngestSubmitting extends IngestState {}

class IngestDone extends IngestState {
  final int photoCount;
  final int clusterCount;
  final int assignedCount;

  /// UIDs of the photos imported in this run. Drives the per-photo
  /// "Add memory" affordance on the done screen.
  final List<String> photoIds;

  IngestDone({
    required this.photoCount,
    required this.clusterCount,
    required this.assignedCount,
    required this.photoIds,
  });
}

class IngestError extends IngestState {
  final String message;
  IngestError(this.message);
}

// ─── Display cluster (post-merge, UI-only) ──────────────────────────────────
//
// Mirror of the React frontend's `DisplayCluster`. A view over one or more
// raw [Cluster]s after the caregiver's merges have been applied. The store
// never sees this — at submit time we expand each display cluster's
// [sourceClusterIds] back into per-source labels and pass `_merges` through
// to [applyClusterLabels] which does the real merge in `applyMerges`.

class _DisplayCluster {
  final String clusterId;
  final List<String> faceIds;
  final List<String> representativeThumbnails;
  final (String, String)? dateRange;

  /// The original cluster ids that fold into this view. A singleton has one
  /// entry equal to [clusterId]; a merged cluster has two or more.
  final List<String> sourceClusterIds;

  const _DisplayCluster({
    required this.clusterId,
    required this.faceIds,
    required this.representativeThumbnails,
    required this.dateRange,
    required this.sourceClusterIds,
  });

  bool get isMerged => sourceClusterIds.length > 1;

  factory _DisplayCluster.singleton(Cluster c) => _DisplayCluster(
        clusterId: c.clusterId,
        faceIds: c.faceIds,
        representativeThumbnails: c.representativeThumbnails,
        dateRange: c.dateRange,
        sourceClusterIds: [c.clusterId],
      );

  factory _DisplayCluster.combined(String rootId, List<Cluster> members) {
    final faces = [for (final m in members) ...m.faceIds];
    final thumbs = [for (final m in members) ...m.representativeThumbnails]
        .take(6)
        .toList();
    final ranges = members
        .map((m) => m.dateRange)
        .whereType<(String, String)>()
        .toList();
    (String, String)? combinedRange;
    if (ranges.isNotEmpty) {
      final starts = [for (final r in ranges) r.$1]..sort();
      final ends = [for (final r in ranges) r.$2]..sort();
      combinedRange = (starts.first, ends.last);
    }
    return _DisplayCluster(
      clusterId: rootId,
      faceIds: faces,
      representativeThumbnails: thumbs,
      dateRange: combinedRange,
      sourceClusterIds: [for (final m in members) m.clusterId],
    );
  }

  /// Stub used only when validation can't find the root cluster (shouldn't
  /// happen in practice, but lets `_validateMergeNow` stay non-throwing).
  factory _DisplayCluster.empty(String id) => _DisplayCluster(
        clusterId: id,
        faceIds: const [],
        representativeThumbnails: const [],
        dateRange: null,
        sourceClusterIds: [id],
      );
}

/// A new-person label the caregiver has tagged on another cluster in this
/// session, surfaced in the "Existing person" picker so the same person can
/// be reused across clusters before submit. Carries the originating
/// `relationRole` (if any) so picking the pending person preserves the
/// kinship choice from the first cluster.
class _PendingPerson {
  final String name;
  final String? relationRole;
  final String? gender;
  final String sourceClusterId;
  const _PendingPerson({
    required this.name,
    required this.relationRole,
    required this.gender,
    required this.sourceClusterId,
  });
}

// ─── Main tab ───────────────────────────────────────────────────────────────

class ManageTab extends StatefulWidget {
  const ManageTab({super.key});

  @override
  State<ManageTab> createState() => _ManageTabState();
}

class _ManageTabState extends State<ManageTab> {
  late final ZekraStore _store;
  IngestState _state = IngestIdle();

  // Review state — labels keyed by *original* clusterId (post-merge UI maps
  // them through the redirect map to whichever display cluster is active).
  // Merges are kept as (surviving, absorbed) pairs in caregiver-tap order;
  // applyMerges + buildRedirectMap chase transitive chains at the seams.
  final Map<String, ClusterLabel> _labels = {};
  final List<List<String>> _merges = [];

  // Multi-select for bulk merge — display cluster ids the caregiver has
  // checkbox-selected. Cleared on reset and after a bulk-merge action.
  final Set<String> _selectedClusterIds = {};

  @override
  void initState() {
    super.initState();
    _store = zekraStore;
  }

  void _reset() {
    setState(() {
      _state = IngestIdle();
      _labels.clear();
      _merges.clear();
      _selectedClusterIds.clear();
    });
  }

  /// face_id → photo_id, derived from the current review state. Used for
  /// click-time merge validation (refuse merging two clusters that share a
  /// photo) without re-walking detections at every callback.
  Map<String, String> _facePhotos(IngestReview review) {
    return {
      for (final d in review.detections) d.faceId: d.photoId,
    };
  }

  /// Validate a candidate merge against the current display state. Returns
  /// null if safe, or a human-readable reason otherwise. Runs at click time
  /// so the caregiver gets an inline message instead of losing all label
  /// work to a thrown exception at submit.
  String? _validateMergeNow(String aId, String bId) {
    final review = _state;
    if (review is! IngestReview) return 'Not in review state';
    final redirect = buildRedirectMap(_merges);
    final rootA = resolveRoot(aId, redirect);
    final rootB = resolveRoot(bId, redirect);
    if (rootA == rootB) return null; // already merged — no-op, not an error

    final displayClusters = _buildDisplayClusters(review.result.clusters);
    final dcA = displayClusters.firstWhere(
      (dc) => dc.clusterId == rootA,
      orElse: () => _DisplayCluster.empty(rootA),
    );
    final dcB = displayClusters.firstWhere(
      (dc) => dc.clusterId == rootB,
      orElse: () => _DisplayCluster.empty(rootB),
    );

    final facePhotos = _facePhotos(review);
    final photosA =
        dcA.faceIds.map((fid) => facePhotos[fid]).whereType<String>().toSet();
    final photosB =
        dcB.faceIds.map((fid) => facePhotos[fid]).whereType<String>().toSet();
    final overlap = photosA.intersection(photosB);
    if (overlap.isNotEmpty) {
      return 'These two groups share a photo, so they must be different '
          'people detected in the same image. Skip the merge — label them '
          'separately.';
    }
    return null;
  }

  /// Compute the visible cluster set after applying [_merges]. Pure over the
  /// raw clusters + the merges list; runs each build (lists are small enough
  /// that memoization isn't worth the bookkeeping).
  List<_DisplayCluster> _buildDisplayClusters(List<Cluster> clusters) {
    final redirect = buildRedirectMap(_merges);
    final groups = <String, List<Cluster>>{};
    for (final c in clusters) {
      final root = resolveRoot(c.clusterId, redirect);
      (groups[root] ??= []).add(c);
    }
    return [
      for (final entry in groups.entries)
        if (entry.value.length == 1)
          _DisplayCluster.singleton(entry.value.first)
        else
          _DisplayCluster.combined(entry.key, entry.value),
    ];
  }

  /// Resolve a label keyed on a display-cluster root id by checking each
  /// source cluster — when a cluster is merged, the label may live under
  /// any of its source ids. First non-skip label wins; otherwise [SkipLabel].
  ClusterLabel _labelFor(_DisplayCluster dc) {
    for (final sourceId in dc.sourceClusterIds) {
      final label = _labels[sourceId];
      if (label != null && label is! SkipLabel) return label;
    }
    return _labels[dc.clusterId] ?? SkipLabel();
  }

  /// Pending people the caregiver has tagged on *other* clusters in this
  /// review session. Surfaced in each cluster's "Existing person" picker
  /// alongside the stored people, so labeling a second cluster as the
  /// already-tagged "Sarah" doesn't require finishing submit first.
  List<_PendingPerson> _pendingPeople(String currentDisplayClusterId) {
    final out = <String, _PendingPerson>{};
    for (final entry in _labels.entries) {
      final label = entry.value;
      if (label is! NewPersonLabel) continue;
      if (label.name.trim().isEmpty) continue;
      // The tag's source cluster id is `entry.key`. Find which display
      // cluster it now belongs to so we can skip self.
      final redirect = buildRedirectMap(_merges);
      final root = resolveRoot(entry.key, redirect);
      if (root == currentDisplayClusterId) continue;
      // De-dup by name so two clusters tagged "Sarah" surface as one entry.
      // The first occurrence wins for `relationRole` — matches the
      // first-write-wins rule in `applyClusterLabels`'s dedupe pass.
      out.putIfAbsent(
        label.name.toLowerCase(),
        () => _PendingPerson(
          name: label.name,
          relationRole: label.relationRole,
          gender: label.gender,
          sourceClusterId: entry.key,
        ),
      );
    }
    return out.values.toList();
  }

  void _onLabelChanged(String displayClusterId, ClusterLabel label) {
    setState(() {
      // Write the label against the display cluster's root id. Source-cluster
      // entries are cleared so resolution via [_labelFor] stays unambiguous
      // after edits to a previously-merged group.
      final review = _state;
      if (review is IngestReview) {
        final redirect = buildRedirectMap(_merges);
        for (final c in review.result.clusters) {
          if (resolveRoot(c.clusterId, redirect) == displayClusterId) {
            _labels[c.clusterId] = label;
          }
        }
      } else {
        _labels[displayClusterId] = label;
      }
    });
  }

  void _onMerge(String aId, String bId) {
    final reason = _validateMergeNow(aId, bId);
    if (reason != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(reason)),
      );
      return;
    }
    setState(() {
      final redirect = buildRedirectMap(_merges);
      final rootA = resolveRoot(aId, redirect);
      final rootB = resolveRoot(bId, redirect);
      if (rootA == rootB) return;
      _merges.add([rootA, rootB]);
      _carryLabel(rootA, rootB);
      _selectedClusterIds.remove(rootB);
    });
  }

  /// Bulk merge: take the lowest-id cluster as surviving and absorb the rest
  /// in click order. Per-pair validation runs at the seam; failures abort
  /// the bulk action with a snackbar so the caregiver can adjust.
  void _onMergeSelected() {
    final ids = _selectedClusterIds.toList();
    if (ids.length < 2) return;
    final surviving = ids.first;
    final absorbed = ids.sublist(1);
    for (final other in absorbed) {
      final reason = _validateMergeNow(surviving, other);
      if (reason != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(reason)),
        );
        return;
      }
    }
    setState(() {
      for (final other in absorbed) {
        final redirect = buildRedirectMap(_merges);
        final rootA = resolveRoot(surviving, redirect);
        final rootB = resolveRoot(other, redirect);
        if (rootA == rootB) continue;
        _merges.add([rootA, rootB]);
        _carryLabel(rootA, rootB);
      }
      _selectedClusterIds.clear();
    });
  }

  /// On merge, if the surviving root has no label but the absorbed one does,
  /// adopt it. Saves the caregiver from re-labeling after a merge.
  void _carryLabel(String survivingRoot, String absorbedRoot) {
    final survivingLabel = _labels[survivingRoot];
    final absorbedLabel = _labels[absorbedRoot];
    if ((survivingLabel == null || survivingLabel is SkipLabel) &&
        absorbedLabel != null &&
        absorbedLabel is! SkipLabel) {
      _labels[survivingRoot] = absorbedLabel;
    }
  }

  void _onUnmerge(String displayClusterId) {
    setState(() {
      // Drop every merge whose resolved root is this display cluster, then
      // rebuild merges from the survivors so transitive chains stay sane.
      final keep = <List<String>>[];
      for (final pair in _merges) {
        // Replay merges before this point to know what root *this* pair
        // would have resolved to under the rebuilt list.
        final replayRedirect = buildRedirectMap(keep);
        final rootA = resolveRoot(pair[0], replayRedirect);
        final rootB = resolveRoot(pair[1], replayRedirect);
        if (rootA == displayClusterId || rootB == displayClusterId) continue;
        keep.add(pair);
      }
      _merges
        ..clear()
        ..addAll(keep);
      _selectedClusterIds.remove(displayClusterId);
    });
  }

  void _onToggleSelect(String displayClusterId) {
    setState(() {
      if (_selectedClusterIds.contains(displayClusterId)) {
        _selectedClusterIds.remove(displayClusterId);
      } else {
        _selectedClusterIds.add(displayClusterId);
      }
    });
  }

  Future<void> _handleUpload(List<String> imagePaths, String? batchLabel) async {
    setState(() {
      _state = IngestUploading(photoCount: imagePaths.length);
    });

    try {
      final result = await runIngestPipeline(
        _store,
        faceEmbedder,
        imagePaths,
        batchLabel: batchLabel,
      );

      // Collect all detections for applyClusterLabels later
      final detections = <DetectedFace>[];
      for (final cluster in result.clusters) {
        for (final faceId in cluster.faceIds) {
          final face = _store.getFaceByUid(faceId);
          if (face != null) {
            detections.add(DetectedFace(
              faceId: face.uid,
              photoId: face.photo.target?.uid ?? '',
              detectionScore: face.detectionScore,
              boundingBox: face.boundingBox ?? [],
              embedding: face.embedding ?? [],
              thumbnailPath: face.thumbnailPath,
            ));
          }
        }
      }

      if (result.clusters.isEmpty) {
        setState(() {
          _state = IngestDone(
            photoCount: result.photoCount,
            clusterCount: 0,
            assignedCount: result.autoAssignedFaceCount,
            photoIds: result.photoIds,
          );
        });
      } else {
        setState(() {
          _state = IngestReview(result: result, detections: detections);
          // Initialize all labels to SkipLabel
          for (final cluster in result.clusters) {
            _labels[cluster.clusterId] = SkipLabel();
          }
        });
      }
    } catch (e, s) {
      debugPrint('Ingest pipeline crashed: $e\n$s');
      setState(() {
        _state = IngestError(e.toString());
      });
    }
  }

  Future<void> _handleSubmit(IngestReview review) async {
    setState(() => _state = IngestSubmitting());

    // Each display cluster's resolved label flows back to every one of its
    // source clusters so [applyClusterLabels] (which iterates the
    // post-applyMerges cluster list) sees a label keyed on the surviving root.
    // Two source clusters of the same merged display cluster end up tagged
    // with the same NewPersonLabel/ExistingPersonLabel — applyMerges discards
    // the absorbed one before labeling, so only the surviving root is read.
    final displayClusters = _buildDisplayClusters(review.result.clusters);
    final resolvedLabels = <String, ClusterLabel>{};
    for (final dc in displayClusters) {
      final label = _labelFor(dc);
      for (final sourceId in dc.sourceClusterIds) {
        resolvedLabels[sourceId] = label;
      }
    }

    try {
      await applyClusterLabels(
        _store,
        review.result.clusters,
        resolvedLabels,
        _merges,
        review.detections,
      );

      final assignedCount = displayClusters
          .where((dc) => _labelFor(dc) is! SkipLabel)
          .length;

      setState(() {
        _state = IngestDone(
          photoCount: review.result.photoCount,
          clusterCount: displayClusters.length,
          assignedCount: assignedCount,
          photoIds: review.result.photoIds,
        );
        _labels.clear();
        _merges.clear();
        _selectedClusterIds.clear();
      });
    } catch (e) {
      setState(() {
        _state = IngestError('Failed to save: $e');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: switch (_state) {
        IngestIdle() => _UploadArea(
            onUpload: _handleUpload,
            store: _store,
          ),
        IngestUploading(photoCount: final count, statusMessage: final msg) =>
          _LoadingView(message: '$msg\n$count photos'),
        IngestReview() => _ReviewPanel(
            review: _state as IngestReview,
            store: _store,
            displayClusters:
                _buildDisplayClusters((_state as IngestReview).result.clusters),
            labelFor: _labelFor,
            pendingPeopleFor: _pendingPeople,
            mergeCount: _merges.length,
            selectedIds: _selectedClusterIds,
            onLabelChanged: _onLabelChanged,
            onMerge: _onMerge,
            onUnmerge: _onUnmerge,
            onToggleSelect: _onToggleSelect,
            onMergeSelected: _onMergeSelected,
            onClearSelection: () =>
                setState(() => _selectedClusterIds.clear()),
            isMerged: (a, b) {
              final redirect = buildRedirectMap(_merges);
              return resolveRoot(a, redirect) == resolveRoot(b, redirect);
            },
            onSubmit: () => _handleSubmit(_state as IngestReview),
            onCancel: _reset,
          ),
        IngestSubmitting() => const _LoadingView(message: 'Saving labels...'),
        IngestDone(
          photoCount: final photos,
          clusterCount: final clusters,
          assignedCount: final assigned,
          photoIds: final ids,
        ) =>
          _DoneView(
            photoCount: photos,
            clusterCount: clusters,
            assignedCount: assigned,
            photoIds: ids,
            store: _store,
            onReset: _reset,
          ),
        IngestError(message: final msg) => _ErrorView(
            message: msg,
            onRetry: _reset,
          ),
      },
    );
  }
}

// ─── Upload area ────────────────────────────────────────────────────────────

class _UploadArea extends StatefulWidget {
  final Future<void> Function(List<String> paths, String? batchLabel) onUpload;
  final ZekraStore store;

  const _UploadArea({required this.onUpload, required this.store});

  @override
  State<_UploadArea> createState() => _UploadAreaState();
}

class _UploadAreaState extends State<_UploadArea> {
  final _picker = ImagePicker();
  final _batchLabelController = TextEditingController();
  final _selectedFiles = <XFile>[];

  @override
  void dispose() {
    _batchLabelController.dispose();
    super.dispose();
  }

  Future<void> _pickPhotos() async {
    // No imageQuality cap: Android re-encodes when set, which strips EXIF
    // (date_taken, GPS). Caregiver upload is the only path where we want the
    // original metadata to survive — patient identification flows can keep
    // size compression because they don't persist the photo.
    final picked = await _picker.pickMultiImage();
    if (picked.isNotEmpty) {
      setState(() => _selectedFiles.addAll(picked));
    }
  }

  Future<void> _takePhoto() async {
    final taken = await _picker.pickImage(source: ImageSource.camera);
    if (taken != null) {
      setState(() => _selectedFiles.add(taken));
    }
  }

  void _removePhoto(int index) {
    setState(() => _selectedFiles.removeAt(index));
  }

  void _upload() {
    if (_selectedFiles.isEmpty) return;
    final paths = _selectedFiles.map((f) => f.path).toList();
    final label = _batchLabelController.text.trim();
    widget.onUpload(paths, label.isNotEmpty ? label : null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final peopleCount = widget.store.listPeople().length;
    final isEmpty = _selectedFiles.isEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isEmpty) ...[
            gapSmall,
            // Hero: illustrative stack of photo cards with a face-detect dot.
            // Communicates "we look at faces in your photos" without any
            // copy needing to spell it out.
            _UploadHero(),
            gapLarge,
            Text(
              'Add photos of the people in Nora\'s life',
              style: theme.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Faces are sorted automatically — you just label each group with a name.',
              style: theme.textTheme.bodyLarge
                  ?.copyWith(color: colors.onSurfaceVariant, height: 1.35),
              textAlign: TextAlign.center,
            ),
            if (peopleCount > 0) ...[
              const SizedBox(height: 12),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$peopleCount ${peopleCount == 1 ? 'person' : 'people'} in the family so far',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
            gapLarge,
          ] else ...[
            gapSmall,
            Text('Add photos', style: theme.textTheme.headlineLarge),
            gapSmall,
            Text(
              "$peopleCount ${peopleCount == 1 ? 'person' : 'people'} in the family so far",
              style: theme.textTheme.bodyLarge
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
            gapMedium,
          ],

          // Primary CTA — opens the system multi-picker. Secondary camera
          // affordance is a small inline pill so the bulk-pick path stays
          // the obvious one.
          FilledButton.icon(
            onPressed: _pickPhotos,
            icon: const Icon(Icons.photo_library_rounded, size: 22),
            label: Text(
              isEmpty ? 'Choose from photos' : 'Add more photos',
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _takePhoto,
            icon: const Icon(Icons.photo_camera_outlined, size: 20),
            label: const Text('Or take a photo now'),
          ),

          // Selected photos preview — responsive grid scales for bulk.
          if (_selectedFiles.isNotEmpty) ...[
            gapMedium,
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.collections_outlined,
                          size: 16, color: colors.onPrimaryContainer),
                      const SizedBox(width: 6),
                      Text(
                        '${_selectedFiles.length} ${_selectedFiles.length == 1 ? 'photo' : 'photos'} ready',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: () => setState(() => _selectedFiles.clear()),
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('Clear'),
                ),
              ],
            ),
            gapSmall,
            // GridView, not horizontal strip — bulk uploads of 20+ photos
            // are unusable when squeezed into a single scrollable row.
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _selectedFiles.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemBuilder: (context, index) {
                return DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.10),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.file(
                          File(_selectedFiles[index].path),
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.55),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => _removePhoto(index),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.close,
                                  size: 16, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            // Optional batch label — tucked under the photos so it doesn't
            // grab attention before there's anything to label. Outlined
            // input + label-icon affordance makes it discoverable as a
            // useful-but-skippable touch.
            gapMedium,
            TextField(
              controller: _batchLabelController,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.label_outline, size: 20),
                labelText: 'Label this batch (optional)',
                hintText: 'e.g. Family reunion 2024',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),

            gapLarge,
            Semantics(
              label: 'Process ${_selectedFiles.length} photos for face detection',
              child: FilledButton.icon(
                onPressed: _upload,
                icon: const Icon(Icons.auto_awesome_rounded, size: 22),
                label: Text(
                  'Find faces in ${_selectedFiles.length} ${_selectedFiles.length == 1 ? 'photo' : 'photos'}',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(60),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ),
          ],
          gapLarge,
        ],
      ),
    );
  }
}

// ─── Review panel ───────────────────────────────────────────────────────────

class _ReviewPanel extends StatelessWidget {
  final IngestReview review;
  final ZekraStore store;
  final List<_DisplayCluster> displayClusters;
  final ClusterLabel Function(_DisplayCluster) labelFor;
  final List<_PendingPerson> Function(String displayClusterId) pendingPeopleFor;
  final int mergeCount;
  final Set<String> selectedIds;
  final void Function(String displayClusterId, ClusterLabel label)
      onLabelChanged;
  final void Function(String aId, String bId) onMerge;
  final void Function(String displayClusterId) onUnmerge;
  final void Function(String displayClusterId) onToggleSelect;
  final VoidCallback onMergeSelected;
  final VoidCallback onClearSelection;
  final bool Function(String aId, String bId) isMerged;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  const _ReviewPanel({
    required this.review,
    required this.store,
    required this.displayClusters,
    required this.labelFor,
    required this.pendingPeopleFor,
    required this.mergeCount,
    required this.selectedIds,
    required this.onLabelChanged,
    required this.onMerge,
    required this.onUnmerge,
    required this.onToggleSelect,
    required this.onMergeSelected,
    required this.onClearSelection,
    required this.isMerged,
    required this.onSubmit,
    required this.onCancel,
  });

  /// Friendly per-display-cluster name from current labels — used in the
  /// merge-hint copy ("**Sarah** and **Sarah**…") instead of raw cluster ids.
  /// Falls back to a short prefix of the cluster id when unlabeled.
  Map<String, String> _buildDisplayNames() {
    final out = <String, String>{};
    for (final dc in displayClusters) {
      final label = labelFor(dc);
      switch (label) {
        case ExistingPersonLabel(personUid: final uid):
          final person = store.getPersonByUid(uid);
          out[dc.clusterId] =
              person?.name ?? 'Group ${dc.clusterId.substring(0, 4)}';
        case NewPersonLabel(name: final name) when name.trim().isNotEmpty:
          out[dc.clusterId] = name;
        default:
          out[dc.clusterId] = 'Group ${dc.clusterId.substring(0, 4)}';
      }
    }
    return out;
  }

  /// Raw cluster id → display root id, so merge hints (which reference
  /// original ids) can resolve into the right display cluster's friendly name.
  Map<String, String> _sourceToRoot() {
    final out = <String, String>{};
    for (final dc in displayClusters) {
      for (final sourceId in dc.sourceClusterIds) {
        out[sourceId] = dc.clusterId;
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final result = review.result;
    final mergeHints = result.mergeHints;

    final displayNames = _buildDisplayNames();
    final sourceToRoot = _sourceToRoot();

    final labeledCount =
        displayClusters.where((dc) => labelFor(dc) is! SkipLabel).length;
    final totalCount = displayClusters.length;

    // Aggregate face-search candidates from all source clusters of each
    // display cluster, so merging two clusters surfaces the union of their
    // suggestions ranked by best score per person.
    final aggregated = <String, List<FaceCandidate>>{};
    for (final dc in displayClusters) {
      final best = <String, FaceCandidate>{};
      for (final sourceId in dc.sourceClusterIds) {
        for (final cand in result.clusterCandidates[sourceId] ?? const []) {
          final prior = best[cand.personId];
          if (prior == null || cand.score > prior.score) {
            best[cand.personId] = cand;
          }
        }
      }
      aggregated[dc.clusterId] = best.values.toList()
        ..sort((a, b) => b.score.compareTo(a.score));
    }

    return Stack(
      children: [
        Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Review Clusters',
                            style: theme.textTheme.headlineMedium),
                        const SizedBox(height: 4),
                        Text(
                          '$labeledCount of $totalCount labeled'
                          '${mergeCount > 0 ? " · $mergeCount merge${mergeCount > 1 ? "s" : ""} applied" : ""}',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: onSubmit,
                    child: const Text('Submit'),
                  ),
                ],
              ),
            ),

            // Content
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16, 0, 16, selectedIds.length >= 2 ? 88 : 16,
                ),
                children: [
                  if (mergeHints.isNotEmpty) ...[
                    Text('Suggested Merges',
                        style: theme.textTheme.titleMedium),
                    gapSmall,
                    for (final hint in mergeHints)
                      _MergeHintCard(
                        hint: hint,
                        nameA: displayNames[sourceToRoot[hint.clusterAId]] ??
                            'Group',
                        nameB: displayNames[sourceToRoot[hint.clusterBId]] ??
                            'Group',
                        merged: isMerged(hint.clusterAId, hint.clusterBId),
                        onMerge: onMerge,
                      ),
                    gapMedium,
                    const Divider(),
                    gapSmall,
                  ],

                  for (final dc in displayClusters)
                    _ClusterCard(
                      displayCluster: dc,
                      candidates: aggregated[dc.clusterId],
                      pendingPeople: pendingPeopleFor(dc.clusterId),
                      store: store,
                      faceThumbnails: {
                        for (final detection in review.detections)
                          detection.faceId: detection.thumbnailPath,
                      },
                      currentLabel: labelFor(dc),
                      selected: selectedIds.contains(dc.clusterId),
                      onLabelChanged: (label) =>
                          onLabelChanged(dc.clusterId, label),
                      onToggleSelect: () => onToggleSelect(dc.clusterId),
                      onUnmerge: dc.isMerged
                          ? () => onUnmerge(dc.clusterId)
                          : null,
                    ),

                  gapLarge,
                ],
              ),
            ),
          ],
        ),

        // Sticky bulk-merge toolbar — appears when 2+ clusters are selected,
        // anchored to the bottom so it doesn't push content around.
        if (selectedIds.length >= 2)
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(12),
              color: colors.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Icon(Icons.merge, color: colors.onPrimaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${selectedIds.length} groups selected',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: onClearSelection,
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: onMergeSelected,
                      icon: const Icon(Icons.merge, size: 18),
                      label: const Text('Merge selected'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ─── Merge hint card ────────────────────────────────────────────────────────

class _MergeHintCard extends StatelessWidget {
  final MergeHint hint;
  final String nameA;
  final String nameB;
  final bool merged;
  final void Function(String, String) onMerge;

  const _MergeHintCard({
    required this.hint,
    required this.nameA,
    required this.nameB,
    required this.merged,
    required this.onMerge,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final percent = (hint.score * 100).toStringAsFixed(0);

    return Card(
      color: merged ? colors.secondaryContainer : colors.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(
              merged ? Icons.check_circle : Icons.merge,
              color: merged
                  ? colors.onSecondaryContainer
                  : colors.onTertiaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: merged
                            ? colors.onSecondaryContainer
                            : colors.onTertiaryContainer,
                      ),
                      children: [
                        TextSpan(
                          text: nameA,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const TextSpan(text: ' and '),
                        TextSpan(
                          text: nameB,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextSpan(
                          text: merged
                              ? ' — merged'
                              : ' might be the same person',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$percent% match · ${hint.reason}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: merged
                          ? colors.onSecondaryContainer
                          : colors.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            if (merged)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'Merged',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSecondaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              )
            else
              FilledButton.tonal(
                onPressed: () => onMerge(hint.clusterAId, hint.clusterBId),
                child: const Text('Merge'),
              ),
          ],
        ),
      ),
    );
  }
}

// ─── Cluster card ───────────────────────────────────────────────────────────

class _ClusterCard extends StatefulWidget {
  final _DisplayCluster displayCluster;
  final List<FaceCandidate>? candidates;
  final List<_PendingPerson> pendingPeople;
  final ZekraStore store;

  /// faceId → on-disk thumbnail path. Used to render every face in the
  /// cluster, not just the 3 representatives. Confirming a cluster is
  /// much easier when the caregiver can see all the photos that fell into
  /// it before agreeing on a label.
  final Map<String, String> faceThumbnails;

  final ClusterLabel currentLabel;
  final bool selected;
  final ValueChanged<ClusterLabel> onLabelChanged;
  final VoidCallback onToggleSelect;

  /// Provided only when the cluster is the result of a merge — null on
  /// singletons. Triggers the small unmerge button in the header.
  final VoidCallback? onUnmerge;

  const _ClusterCard({
    required this.displayCluster,
    required this.candidates,
    required this.pendingPeople,
    required this.store,
    required this.faceThumbnails,
    required this.currentLabel,
    required this.selected,
    required this.onLabelChanged,
    required this.onToggleSelect,
    required this.onUnmerge,
  });

  @override
  State<_ClusterCard> createState() => _ClusterCardState();
}

class _ClusterCardState extends State<_ClusterCard> {
  // 'skip' | 'existing' | 'new'
  String _mode = 'skip';
  String? _selectedPersonUid;
  final _newNameController = TextEditingController();

  /// Optional relationship-to-SELF chosen for a "New person" label. One of
  /// [RelationRole.all]. Stays null when the caregiver wants to label the
  /// face but defer kinship setup.
  String? _relationRole;

  /// Optional gender (`'female' | 'male' | null`) used only to refine narrative
  /// labels like sibling→sister/brother.
  String? _gender;

  @override
  void initState() {
    super.initState();
    _syncFromLabel(widget.currentLabel);
  }

  @override
  void didUpdateWidget(_ClusterCard old) {
    super.didUpdateWidget(old);
    if (widget.currentLabel != old.currentLabel) {
      _syncFromLabel(widget.currentLabel);
    }
  }

  void _syncFromLabel(ClusterLabel label) {
    switch (label) {
      case ExistingPersonLabel(personUid: final uid):
        _mode = 'existing';
        _selectedPersonUid = uid;
      case NewPersonLabel(
          name: final name,
          relationRole: final role,
          gender: final g,
        ):
        _mode = 'new';
        _newNameController.text = name;
        _relationRole = role;
        _gender = g;
      case SkipLabel():
        _mode = 'skip';
    }
  }

  void _emitLabel() {
    switch (_mode) {
      case 'existing':
        if (_selectedPersonUid != null) {
          widget.onLabelChanged(ExistingPersonLabel(_selectedPersonUid!));
        }
      case 'new':
        final name = _newNameController.text.trim();
        if (name.isNotEmpty) {
          widget.onLabelChanged(
            NewPersonLabel(name,
                relationRole: _relationRole, gender: _gender),
          );
        }
      default:
        widget.onLabelChanged(SkipLabel());
    }
  }

  @override
  void dispose() {
    _newNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cluster = widget.displayCluster;
    final candidates = widget.candidates;
    final people = widget.store.listPeople();
    final pendingPeople = widget.pendingPeople;

    // The "Existing person" picker uses string values: real Person.uid for
    // stored people, "pending:<sourceClusterId>" for caregiver-tagged-in-this-
    // session new people. The submit step folds both into the same merge so
    // tagging cluster B as cluster A's pending "Sarah" produces one Person.
    final pendingPrefix = 'pending:';

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      // A subtle outline highlights the card when checkbox-selected for
      // bulk merge — the source-of-truth on selection state lives in the
      // _ManageTabState set, not on the card itself.
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: widget.selected
            ? BorderSide(color: colors.primary, width: 2)
            : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header — selection checkbox, face count, optional merge badge
            // and unmerge button, optional date range. Shrinkwraps so it
            // stays one line on a Pixel.
            Row(
              children: [
                Checkbox(
                  value: widget.selected,
                  onChanged: (_) => widget.onToggleSelect(),
                  visualDensity: VisualDensity.compact,
                ),
                Icon(Icons.face, size: 24, color: colors.primary),
                const SizedBox(width: 8),
                Text(
                  '${cluster.faceIds.length} faces',
                  style: theme.textTheme.titleMedium,
                ),
                if (cluster.isMerged) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'merged from ${cluster.sourceClusterIds.length}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.call_split, size: 20),
                    tooltip: 'Unmerge',
                    onPressed: widget.onUnmerge,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
                const Spacer(),
                if (cluster.dateRange != null)
                  Text(
                    '${cluster.dateRange!.$1} - ${cluster.dateRange!.$2}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
              ],
            ),

            gapSmall,

            // Thumbnails — hero representative + secondary strip. Promotes
            // the centroid-nearest face to a bigger card so the caregiver
            // can recognize who they're labeling at a glance, with the rest
            // of the cluster shown as a strip alongside for context.
            Builder(builder: (_) {
              final ordered = <String>[
                ...cluster.representativeThumbnails,
                for (final fid in cluster.faceIds)
                  if (widget.faceThumbnails[fid] != null &&
                      !cluster.representativeThumbnails
                          .contains(widget.faceThumbnails[fid]))
                    widget.faceThumbnails[fid]!,
              ];
              if (ordered.isEmpty) return const SizedBox.shrink();
              final hero = ordered.first;
              final rest = ordered.skip(1).toList();
              return Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: File(hero).existsSync()
                              ? Image.file(File(hero),
                                  width: 132, height: 132, fit: BoxFit.cover)
                              : Container(
                                  width: 132,
                                  height: 132,
                                  color: colors.surfaceContainerHighest,
                                  child: Icon(Icons.face,
                                      size: 48,
                                      color: colors.outlineVariant),
                                ),
                        ),
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${cluster.faceIds.length} ${cluster.faceIds.length == 1 ? "face" : "faces"}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 10),
                    if (rest.isNotEmpty)
                      Expanded(
                        child: SizedBox(
                          height: 132,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: rest.length,
                            itemBuilder: (context, index) {
                              final path = rest[index];
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: File(path).existsSync()
                                      ? Image.file(File(path),
                                          width: 62,
                                          height: 132,
                                          fit: BoxFit.cover)
                                      : Container(
                                          width: 62,
                                          height: 132,
                                          color: colors.surfaceContainerHighest,
                                          child: Icon(Icons.face,
                                              color: colors.outlineVariant),
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }),

            // Candidate suggestions
            if (candidates != null && candidates.isNotEmpty) ...[
              Text('Possible matches:', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  for (final candidate in candidates)
                    ActionChip(
                      avatar: Icon(
                        Icons.person,
                        size: 18,
                        color: candidate.confidenceTier == 'high'
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      label: Text(
                        '${candidate.personName} (${(candidate.score * 100).toStringAsFixed(0)}%)',
                      ),
                      backgroundColor: candidate.confidenceTier == 'high'
                          ? colors.primaryContainer
                          : null,
                      onPressed: () {
                        setState(() {
                          _mode = 'existing';
                          _selectedPersonUid = candidate.personId;
                        });
                        widget.onLabelChanged(ExistingPersonLabel(candidate.personId));
                      },
                    ),
                ],
              ),
              gapSmall,
            ],

            // Label control
            const Divider(),
            gapSmall,

            // Mode selector
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'skip', label: Text('Skip'), icon: Icon(Icons.skip_next)),
                ButtonSegment(value: 'existing', label: Text('Existing'), icon: Icon(Icons.person)),
                ButtonSegment(value: 'new', label: Text('New'), icon: Icon(Icons.person_add)),
              ],
              selected: {_mode},
              onSelectionChanged: (selected) {
                setState(() => _mode = selected.first);
                _emitLabel();
              },
            ),

            gapSmall,

            // Mode-specific input
            if (_mode == 'existing') ...[
              DropdownButtonFormField<String>(
                initialValue: _selectedPersonUid,
                decoration: const InputDecoration(labelText: 'Select person'),
                items: [
                  // Pending = caregiver tagged this name on another cluster
                  // in this session but hasn't submitted yet. Picking one
                  // re-uses the same NewPersonLabel so both clusters fold
                  // into one Person at submit time.
                  if (pendingPeople.isNotEmpty) ...[
                    for (final pp in pendingPeople)
                      DropdownMenuItem(
                        value: '$pendingPrefix${pp.sourceClusterId}',
                        child: Row(
                          children: [
                            Icon(Icons.person_add_alt_1,
                                size: 16, color: colors.primary),
                            const SizedBox(width: 6),
                            Text('${pp.name} (just added)'),
                          ],
                        ),
                      ),
                  ],
                  for (final person in people)
                    DropdownMenuItem(
                      value: person.uid,
                      child: Text(person.name),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _selectedPersonUid = value);
                  if (value.startsWith(pendingPrefix)) {
                    final pp = pendingPeople.firstWhere(
                      (p) =>
                          'pending:${p.sourceClusterId}' == value,
                    );
                    widget.onLabelChanged(
                      NewPersonLabel(pp.name,
                          relationRole: pp.relationRole, gender: pp.gender),
                    );
                  } else {
                    widget.onLabelChanged(ExistingPersonLabel(value));
                  }
                },
              ),
            ],

            if (_mode == 'new') ...[
              TextField(
                controller: _newNameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Sarah',
                ),
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => _emitLabel(),
              ),
              gapSmall,
              Text(
                'Relationship (optional)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              // Role chips. Wraps so it stays inside the card on Pixel widths.
              // Tapping a selected chip clears the role (matches the "skip
              // relationship" affordance from the People graph add-relative
              // sheet without needing a separate "none" button).
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final role in RelationRole.all)
                    ChoiceChip(
                      label: Text(RelationRole.label(role)),
                      selected: _relationRole == role,
                      onSelected: (selected) {
                        setState(() {
                          _relationRole = selected ? role : null;
                        });
                        _emitLabel();
                      },
                    ),
                ],
              ),
              gapSmall,
              Text(
                'Gender (optional)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in const [
                    ('female', 'Female'),
                    ('male', 'Male'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _gender == entry.$1,
                      onSelected: (selected) {
                        setState(() {
                          _gender = selected ? entry.$1 : null;
                        });
                        _emitLabel();
                      },
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─── Loading / Done / Error views ───────────────────────────────────────────

class _LoadingView extends StatelessWidget {
  final String message;
  const _LoadingView({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 60, height: 60,
            child: CircularProgressIndicator(strokeWidth: 4),
          ),
          gapLarge,
          Text(message, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _DoneView extends StatefulWidget {
  final int photoCount;
  final int clusterCount;
  final int assignedCount;
  final List<String> photoIds;
  final ZekraStore store;
  final VoidCallback onReset;

  const _DoneView({
    required this.photoCount,
    required this.clusterCount,
    required this.assignedCount,
    required this.photoIds,
    required this.store,
    required this.onReset,
  });

  @override
  State<_DoneView> createState() => _DoneViewState();
}

class _DoneViewState extends State<_DoneView> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final photos = widget.photoIds
        .map((uid) => widget.store.getPhotoByUid(uid))
        .whereType<PhotoEntity>()
        .toList();

    return ListView(
      padding: edgeInsets,
      children: [
        gapLarge,
        Icon(Icons.check_circle, size: 64, color: colors.primary),
        gapSmall,
        Text(
          'Ingest Complete',
          style: theme.textTheme.headlineMedium,
          textAlign: TextAlign.center,
        ),
        gapSmall,
        Text(
          '${widget.photoCount} photos processed\n'
          '${widget.clusterCount} clusters found\n'
          '${widget.assignedCount} people assigned',
          style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
        gapLarge,
        if (photos.isNotEmpty) ...[
          Text(
            'Attach a memory to each photo',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Memories give Zekra something to share when the patient sees this '
            'photo. You can skip and add later from the Memories tab.',
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
          gapMedium,
          for (final photo in photos)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _PhotoMemoryRow(
                photo: photo,
                store: widget.store,
                onChanged: () => setState(() {}),
              ),
            ),
          gapMedium,
        ],
        OutlinedButton.icon(
          onPressed: widget.onReset,
          icon: const Icon(Icons.add_photo_alternate),
          label: const Text('Upload More Photos'),
        ),
        gapSmall,
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.check_rounded),
          label: const Text('Back to People'),
        ),
        gapLarge,
      ],
    );
  }
}

/// One row per just-uploaded photo on the ingest-done screen. Shows the
/// photo thumbnail, who Zekra detected in it, and an "Add memory" button
/// that opens [MemoryFormPage] with the photo + people prefilled. Flips to
/// "Memory attached" once the caregiver saves so the same row isn't tapped
/// twice.
class _PhotoMemoryRow extends StatelessWidget {
  final PhotoEntity photo;
  final ZekraStore store;
  final VoidCallback onChanged;

  const _PhotoMemoryRow({
    required this.photo,
    required this.store,
    required this.onChanged,
  });

  /// People associated with this photo from any source: faces ArcFace
  /// auto-assigned + people the caregiver tagged in the attached memory.
  /// Reading both means "I tagged Sarah here" shows up on the ingest-done
  /// row even when face recognition missed her, instead of "No people
  /// tagged yet" lying to the caregiver.
  List<PersonEntity> _peopleInPhoto() {
    final seen = <String>{};
    final out = <PersonEntity>[];
    for (final face in photo.faces) {
      final person = face.person.target;
      if (person == null) continue;
      if (seen.add(person.uid)) out.add(person);
    }
    for (final memory in store.memoriesForPhoto(photo.uid)) {
      for (final person in memory.people) {
        if (seen.add(person.uid)) out.add(person);
      }
    }
    return out;
  }

  Future<void> _openForm(BuildContext context) async {
    final people = _peopleInPhoto();
    final attachedMemory = store.memoriesForPhoto(photo.uid).firstOrNull;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MemoryFormPage(
          existing: attachedMemory,
          prefilledPhoto: attachedMemory == null ? photo : null,
          prefilledPersonUids:
              attachedMemory == null ? people.map((p) => p.uid).toSet() : const {},
        ),
      ),
    );
    if (saved == true) onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final people = _peopleInPhoto();
    final attached = store.memoriesForPhoto(photo.uid).firstOrNull;

    final peopleLine = people.isEmpty
        ? 'No people tagged yet'
        : people.map((p) => p.name).join(', ');

    return Material(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openForm(context),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(photo.filePath),
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    width: 64,
                    height: 64,
                    color: colors.surfaceContainer,
                    child: Icon(Icons.broken_image, color: colors.onSurfaceVariant),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      peopleLine,
                      style: theme.textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      attached != null
                          ? '“${attached.title}”'
                          : 'Tap to add a memory',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: attached != null ? colors.primary : colors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Icon(
                attached != null ? Icons.check_circle : Icons.add_circle_outline,
                color: attached != null ? colors.primary : colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Center(
      child: Padding(
        padding: edgeInsets,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 80, color: colors.error),
            gapMedium,
            Text("Couldn't process those photos",
                style: theme.textTheme.headlineMedium),
            gapSmall,
            Text(
              message,
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            gapLarge,
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── People list page (manual CRUD, accessible from ingest flow) ────────────

class _PeopleListPage extends StatefulWidget {
  final ZekraStore store;
  const _PeopleListPage({required this.store});

  @override
  State<_PeopleListPage> createState() => _PeopleListPageState();
}

class _PeopleListPageState extends State<_PeopleListPage> {
  List<PersonEntity> _people = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    setState(() => _people = widget.store.listPeople());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('People')),
      body: _people.isEmpty
          ? Center(
              child: Text(
                'No people yet.\nUpload photos or add manually.',
                style: theme.textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              itemCount: _people.length,
              itemBuilder: (context, index) {
                final person = _people[index];
                return _PersonCard(
                  person: person,
                  store: widget.store,
                  onChanged: _refresh,
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final result = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => PersonFormPage(store: widget.store),
            ),
          );
          if (result == true) _refresh();
        },
        icon: const Icon(Icons.person_add),
        label: const Text('Add Person'),
      ),
    );
  }
}

// ─── Person card (reused from original manage tab) ──────────────────────────

class _PersonCard extends StatelessWidget {
  final PersonEntity person;
  final ZekraStore store;
  final VoidCallback onChanged;
  const _PersonCard({required this.person, required this.store, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memoryCount = store.memoriesForPerson(person.uid).length;
    final relation = describeRelationToSelf(person.uid, store.relationGraphSnapshot());
    final subtitle = relation == 'family' || relation == 'unknown'
        ? (memoryCount > 0 ? '$memoryCount memories' : '')
        : '$relation${memoryCount > 0 ? " · $memoryCount memories" : ""}';

    return Card(
      child: Semantics(
        label: '${person.name}, $relation',
        child: ListTile(
          leading: CircleAvatar(
            radius: 28,
            backgroundColor: colors.primaryContainer,
            child: Text(
              person.name.isNotEmpty ? person.name[0].toUpperCase() : '?',
              style: theme.textTheme.headlineMedium?.copyWith(color: colors.onPrimaryContainer),
            ),
          ),
          title: Text(person.name, style: theme.textTheme.titleMedium),
          subtitle: subtitle.isEmpty
              ? null
              : Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                ),
          trailing: IconButton(
            onPressed: () => _showActions(context),
            icon: const Icon(Icons.more_vert, size: 24),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => _PersonDetailPage(person: person, store: store, onChanged: onChanged),
            ),
          ),
        ),
      ),
    );
  }

  // Centred AlertDialog over modal bottom sheet — reach is better on tall
  // phones and the actions stay above the system 3-button nav. Matches every
  // other caregiver-side action dialog (memories, reminders, meds, events).
  void _showActions(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(person.name),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, size: 28),
              title: const Text('Edit'),
              onTap: () async {
                Navigator.pop(ctx);
                final result = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) =>
                        PersonFormPage(store: store, existing: person),
                  ),
                );
                if (result == true) onChanged();
              },
            ),
            ListTile(
              leading: Icon(Icons.delete,
                  size: 28, color: Theme.of(context).colorScheme.error),
              title: Text('Delete',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error)),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDelete(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete person?'),
        content: Text('Are you sure you want to remove ${person.name}? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              store.deletePerson(person.uid);
              Navigator.pop(ctx);
              onChanged();
            },
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

// ─── Person detail page ───────────────────────────────────────────────────

class _PersonDetailPage extends StatelessWidget {
  final PersonEntity person;
  final ZekraStore store;
  final VoidCallback onChanged;

  const _PersonDetailPage({
    required this.person,
    required this.store,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memories = store.memoriesForPerson(person.uid);
    final events = store.eventsForPerson(person.uid);

    return Scaffold(
      appBar: AppBar(
        title: Text(person.name),
        actions: [
          IconButton(
            onPressed: () async {
              final result = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => PersonFormPage(store: store, existing: person),
                ),
              );
              if (result == true) {
                onChanged();
                if (context.mounted) Navigator.pop(context);
              }
            },
            icon: const Icon(Icons.edit),
          ),
        ],
      ),
      body: ListView(
        padding: edgeInsets,
        children: [
          Center(
            child: CircleAvatar(
              radius: 48,
              backgroundColor: colors.primaryContainer,
              child: Text(
                person.name.isNotEmpty ? person.name[0].toUpperCase() : '?',
                style: theme.textTheme.displayLarge?.copyWith(color: colors.onPrimaryContainer),
              ),
            ),
          ),
          gapMedium,
          Text(person.name, style: theme.textTheme.headlineLarge, textAlign: TextAlign.center),
          Builder(builder: (_) {
            final relation = describeRelationToSelf(
              person.uid,
              store.relationGraphSnapshot(),
            );
            if (relation == 'family' || relation == 'unknown') {
              return const SizedBox.shrink();
            }
            return Text(
              relation,
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.primary),
              textAlign: TextAlign.center,
            );
          }),

          if (person.description != null && person.description!.isNotEmpty) ...[
            gapMedium,
            Text(person.description!, style: theme.textTheme.bodyLarge),
          ],

          if (person.dateOfBirth != null) ...[
            gapSmall,
            Text(
              'Born: ${person.dateOfBirth}',
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],

          if (memories.isNotEmpty) ...[
            gapLarge,
            Text('Memories', style: theme.textTheme.titleLarge),
            gapSmall,
            for (final memory in memories)
              Card(
                child: ListTile(
                  title: Text(memory.title),
                  subtitle: Text(memory.description, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: memory.date != null ? Text(memory.date!) : null,
                ),
              ),
          ],

          if (events.isNotEmpty) ...[
            gapLarge,
            Text('Events', style: theme.textTheme.titleLarge),
            gapSmall,
            for (final event in events)
              Card(
                child: ListTile(
                  title: Text(event.title),
                  subtitle: Text(event.eventDate),
                ),
              ),
          ],

          gapLarge,
          OutlinedButton.icon(
            onPressed: () async {
              final result = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => _LegacyMemoryFormPage(store: store, person: person),
                ),
              );
              if (result == true) onChanged();
            },
            icon: const Icon(Icons.add),
            label: const Text('Add Memory'),
          ),
          gapLarge,
        ],
      ),
    );
  }
}

// ─── Person form (add / edit) ─────────────────────────────────────────────

class PersonFormPage extends StatefulWidget {
  final ZekraStore store;
  final PersonEntity? existing;

  const PersonFormPage({required this.store, this.existing});

  @override
  State<PersonFormPage> createState() => PersonFormPageState();
}

class PersonFormPageState extends State<PersonFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _dobController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing?.name ?? '');
    _descriptionController = TextEditingController(text: widget.existing?.description ?? '');
    _dobController = TextEditingController(text: widget.existing?.dateOfBirth ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _dobController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    if (widget.existing != null) {
      widget.existing!.name = _nameController.text.trim();
      widget.existing!.description = _descriptionController.text.trim();
      widget.existing!.dateOfBirth = _dobController.text.trim().isNotEmpty
          ? _dobController.text.trim() : null;
      widget.store.putPerson(widget.existing!);
    } else {
      const uuid = Uuid();
      final person = PersonEntity(
        uid: 'p_${uuid.v4().substring(0, 12)}',
        name: _nameController.text.trim(),
        description: _descriptionController.text.trim().isNotEmpty
            ? _descriptionController.text.trim() : null,
        dateOfBirth: _dobController.text.trim().isNotEmpty
            ? _dobController.text.trim() : null,
      );
      widget.store.putPerson(person);
    }

    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;

    return Scaffold(
      appBar: AppBar(title: Text(isEditing ? 'Edit Person' : 'Add Person')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: edgeInsets,
          children: [
            gapMedium,
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. Sarah',
              ),
              textCapitalization: TextCapitalization.words,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
            ),
            gapMedium,
            // Relationships are added in the People graph (caregiver shell →
            // People tab → tap the new person → "Add relative"), not here.
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
                hintText: 'e.g. Lives in Beirut, loves gardening',
              ),
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
            ),
            gapMedium,
            TextFormField(
              controller: _dobController,
              decoration: const InputDecoration(
                labelText: 'Date of birth (optional)',
                hintText: 'e.g. 1985-03-15',
              ),
              keyboardType: TextInputType.datetime,
            ),
            gapLarge,
            FilledButton(
              onPressed: _save,
              child: Text(isEditing ? 'Save Changes' : 'Add Person'),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Memory form (add) ───────────────────────────────────────────────────

class _LegacyMemoryFormPage extends StatefulWidget {
  final ZekraStore store;
  final PersonEntity person;

  const _LegacyMemoryFormPage({required this.store, required this.person});

  @override
  State<_LegacyMemoryFormPage> createState() => _LegacyMemoryFormPageState();
}

class _LegacyMemoryFormPageState extends State<_LegacyMemoryFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _dateController = TextEditingController();

  String? _photoPath;
  PhotoMetadata? _photoMetadata;
  PhotoEntity? _existingPhoto;

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final result = await pickPhotoSource(context, widget.store);
    if (result == null) return;
    setState(() {
      _photoPath = result.filePath;
      _photoMetadata = result.metadata;
      _existingPhoto = result.existingPhoto;
      final dateTaken = result.metadata?.dateTaken;
      if (dateTaken != null && _dateController.text.trim().isEmpty) {
        _dateController.text = dateTaken;
      }
    });
  }

  void _clearPhoto() {
    setState(() {
      _photoPath = null;
      _photoMetadata = null;
      _existingPhoto = null;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    const uuid = Uuid();
    final memory = MemoryEntity(
      uid: 'mem_${uuid.v4().substring(0, 12)}',
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      date: _dateController.text.trim().isNotEmpty ? _dateController.text.trim() : null,
    );

    if (_existingPhoto != null) {
      // Reuse the in-app PhotoEntity instead of inserting a duplicate row.
      memory.photo.target = _existingPhoto;
    } else if (_photoPath != null) {
      final metadata = _photoMetadata ?? await extractMetadata(_photoPath!);
      final photo = PhotoEntity(
        uid: 'ph_${uuid.v4().substring(0, 12)}',
        filePath: _photoPath!,
        label: '',
        dateTaken: metadata.dateTaken,
        gpsLatitude: metadata.gpsLatitude,
        gpsLongitude: metadata.gpsLongitude,
        orientation: metadata.orientation,
      );
      if (metadata.gpsLatitude != null && metadata.gpsLongitude != null) {
        photo.place.target = widget.store.findPlaceForCoordinates(
          metadata.gpsLatitude!,
          metadata.gpsLongitude!,
        );
      }
      widget.store.putPhoto(photo);
      memory.photo.target = photo;
    }

    widget.store.putMemory(memory);

    widget.person.memories.add(memory);
    widget.store.putPerson(widget.person);

    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Add Memory for ${widget.person.name}')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: edgeInsets,
          children: [
            gapMedium,
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'e.g. Wedding Day, Trip to Paris',
              ),
              textCapitalization: TextCapitalization.sentences,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Title is required' : null,
            ),
            gapMedium,
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'What happened? Who was there?',
              ),
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Description is required' : null,
            ),
            gapMedium,
            TextFormField(
              controller: _dateController,
              decoration: const InputDecoration(
                labelText: 'Date (optional)',
                hintText: 'e.g. 1985, Summer 2003',
              ),
            ),
            gapMedium,
            _PerPersonPhotoTile(
              photoPath: _photoPath,
              metadata: _photoMetadata,
              onPick: _pickPhoto,
              onClear: _clearPhoto,
            ),
            gapLarge,
            FilledButton(
              onPressed: _save,
              child: const Text('Save Memory'),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Per-person photo picker tile ───────────────────────────────────────────

class _PerPersonPhotoTile extends StatelessWidget {
  final String? photoPath;
  final PhotoMetadata? metadata;
  final VoidCallback onPick;
  final VoidCallback onClear;

  const _PerPersonPhotoTile({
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
        label: const Text("Attach a photo"),
      );
    }
    final exifLines = <String>[];
    final m = metadata;
    if (m != null) {
      if (m.dateTaken != null) exifLines.add("Taken ${m.dateTaken}");
      if (m.gpsLatitude != null && m.gpsLongitude != null) {
        exifLines.add(
          "GPS ${m.gpsLatitude!.toStringAsFixed(4)}, "
          "${m.gpsLongitude!.toStringAsFixed(4)}",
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
                exifLines.join(" · "),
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
                label: const Text("Replace"),
              ),
              TextButton.icon(
                onPressed: onClear,
                icon: const Icon(Icons.delete_outline),
                label: const Text("Remove"),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Upload hero illustration ───────────────────────────────────────────────

/// Three softly-tinted, overlapping photo cards with a face-detect ring on
/// the front-most one. Pure CSS-style decoration — no images, no allocations
/// per frame — so it's safe to mount on every empty-state rebuild.
class _UploadHero extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 168,
      child: Stack(
        alignment: Alignment.center,
        children: [
          _heroCard(
            offset: const Offset(-58, 8),
            rotation: -0.12,
            background: colors.tertiaryContainer,
            icon: Icons.image_outlined,
            iconColor: colors.onTertiaryContainer,
          ),
          _heroCard(
            offset: const Offset(58, 8),
            rotation: 0.12,
            background: colors.secondaryContainer,
            icon: Icons.image_outlined,
            iconColor: colors.onSecondaryContainer,
          ),
          _heroCard(
            offset: Offset.zero,
            rotation: 0,
            background: colors.primaryContainer,
            icon: Icons.face_retouching_natural,
            iconColor: colors.onPrimaryContainer,
            highlightColor: colors.primary,
            scale: 1.08,
          ),
        ],
      ),
    );
  }

  Widget _heroCard({
    required Offset offset,
    required double rotation,
    required Color background,
    required IconData icon,
    required Color iconColor,
    Color? highlightColor,
    double scale = 1.0,
  }) {
    final size = 124.0 * scale;
    return Transform.translate(
      offset: offset,
      child: Transform.rotate(
        angle: rotation,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
            ],
            border: highlightColor != null
                ? Border.all(color: highlightColor, width: 2)
                : null,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 44, color: iconColor),
              if (highlightColor != null)
                Positioned(
                  right: 14,
                  top: 14,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: highlightColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: background, width: 2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
