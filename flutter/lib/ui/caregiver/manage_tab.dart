import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../../vision/clustering.dart';
import '../../vision/face_embedder.dart';
import '../../vision/face_search.dart';
import '../../vision/ingest_pipeline.dart';
import '../shared/theme.dart';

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
  IngestDone({required this.photoCount, required this.clusterCount, required this.assignedCount});
}

class IngestError extends IngestState {
  final String message;
  IngestError(this.message);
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

  // Review state — labels and merges
  final Map<String, ClusterLabel> _labels = {};
  final List<List<String>> _merges = [];

  @override
  void initState() {
    super.initState();
    _store = ZekraStore(objectboxStore);
  }

  void _reset() {
    setState(() {
      _state = IngestIdle();
      _labels.clear();
      _merges.clear();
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
            assignedCount: 0,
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
    } catch (e) {
      setState(() {
        _state = IngestError('Pipeline failed: $e');
      });
    }
  }

  Future<void> _handleSubmit(IngestReview review) async {
    setState(() => _state = IngestSubmitting());

    try {
      await applyClusterLabels(
        _store,
        review.result.clusters,
        _labels,
        _merges,
        review.detections,
      );

      final assignedCount = _labels.values
          .where((l) => l is! SkipLabel)
          .length;

      setState(() {
        _state = IngestDone(
          photoCount: review.result.photoCount,
          clusterCount: review.result.clusters.length,
          assignedCount: assignedCount,
        );
        _labels.clear();
        _merges.clear();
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
            labels: _labels,
            merges: _merges,
            onLabelChanged: (clusterId, label) {
              setState(() => _labels[clusterId] = label);
            },
            onMerge: (clusterA, clusterB) {
              setState(() => _merges.add([clusterA, clusterB]));
            },
            onSubmit: () => _handleSubmit(_state as IngestReview),
            onCancel: _reset,
          ),
        IngestSubmitting() => const _LoadingView(message: 'Saving labels...'),
        IngestDone(
          photoCount: final photos,
          clusterCount: final clusters,
          assignedCount: final assigned,
        ) =>
          _DoneView(
            photoCount: photos,
            clusterCount: clusters,
            assignedCount: assigned,
            onReset: _reset,
            onViewPeople: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => _PeopleListPage(store: _store)),
            ),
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
    final picked = await _picker.pickMultiImage(imageQuality: 85);
    if (picked.isNotEmpty) {
      setState(() => _selectedFiles.addAll(picked));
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

    return SingleChildScrollView(
      padding: edgeInsets,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          gapMedium,
          Text('Photo Ingest', style: theme.textTheme.headlineLarge),
          gapSmall,
          Text(
            'Upload photos to detect and cluster faces',
            style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
          ),

          if (peopleCount > 0) ...[
            gapSmall,
            Text(
              '$peopleCount people in database',
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.primary),
            ),
          ],

          gapLarge,

          // Drop zone / picker
          Semantics(
            label: 'Select photos for face detection',
            child: InkWell(
              onTap: _pickPhotos,
              borderRadius: BorderRadius.circular(16),
              child: Container(
                height: 180,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: colors.outlineVariant,
                    width: 2,
                    strokeAlign: BorderSide.strokeAlignCenter,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  color: colors.surfaceContainerHighest,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_photo_alternate, size: 48, color: colors.primary),
                      gapSmall,
                      Text(
                        'Tap to select photos',
                        style: theme.textTheme.titleMedium?.copyWith(color: colors.primary),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Select multiple photos of family and friends',
                        style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Selected photos preview
          if (_selectedFiles.isNotEmpty) ...[
            gapMedium,
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${_selectedFiles.length} photos selected',
                  style: theme.textTheme.titleMedium,
                ),
                TextButton(
                  onPressed: () => setState(() => _selectedFiles.clear()),
                  child: const Text('Clear all'),
                ),
              ],
            ),
            gapSmall,
            SizedBox(
              height: 100,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _selectedFiles.length,
                itemBuilder: (context, index) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(
                            File(_selectedFiles[index].path),
                            width: 100,
                            height: 100,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: GestureDetector(
                            onTap: () => _removePhoto(index),
                            child: Container(
                              decoration: BoxDecoration(
                                color: colors.error,
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(4),
                              child: Icon(Icons.close, size: 16, color: colors.onError),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

            // Batch label
            gapMedium,
            TextField(
              controller: _batchLabelController,
              decoration: const InputDecoration(
                labelText: 'Batch label (optional)',
                hintText: 'e.g. Family reunion 2024',
              ),
            ),

            // Upload button
            gapLarge,
            Semantics(
              label: 'Process ${_selectedFiles.length} photos for face detection',
              child: FilledButton.icon(
                onPressed: _upload,
                icon: const Icon(Icons.upload, size: 28),
                label: Text('Process ${_selectedFiles.length} Photos'),
              ),
            ),
          ],

          // Quick action: manage people manually
          gapLarge,
          const Divider(),
          gapSmall,
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => _PeopleListPage(store: widget.store)),
            ),
            icon: const Icon(Icons.people),
            label: const Text('View / Add People Manually'),
          ),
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
  final Map<String, ClusterLabel> labels;
  final List<List<String>> merges;
  final void Function(String clusterId, ClusterLabel label) onLabelChanged;
  final void Function(String clusterA, String clusterB) onMerge;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  const _ReviewPanel({
    required this.review,
    required this.store,
    required this.labels,
    required this.merges,
    required this.onLabelChanged,
    required this.onMerge,
    required this.onSubmit,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final result = review.result;
    final clusters = result.clusters;
    final mergeHints = result.mergeHints;

    final labeledCount = labels.values.where((l) => l is! SkipLabel).length;

    return Column(
      children: [
        // Header bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Review Clusters', style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 4),
                    Text(
                      '$labeledCount of ${clusters.length} labeled',
                      style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              TextButton(onPressed: onCancel, child: const Text('Cancel')),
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
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              // Merge hints
              if (mergeHints.isNotEmpty) ...[
                Text('Suggested Merges', style: theme.textTheme.titleMedium),
                gapSmall,
                for (final hint in mergeHints)
                  _MergeHintCard(
                    hint: hint,
                    clusters: clusters,
                    onMerge: onMerge,
                  ),
                gapMedium,
                const Divider(),
                gapSmall,
              ],

              // Cluster cards
              for (final cluster in clusters)
                _ClusterCard(
                  cluster: cluster,
                  candidates: result.clusterCandidates[cluster.clusterId],
                  store: store,
                  currentLabel: labels[cluster.clusterId] ?? SkipLabel(),
                  onLabelChanged: (label) => onLabelChanged(cluster.clusterId, label),
                ),

              gapLarge,
            ],
          ),
        ),
      ],
    );
  }
}

// ─── Merge hint card ────────────────────────────────────────────────────────

class _MergeHintCard extends StatelessWidget {
  final MergeHint hint;
  final List<Cluster> clusters;
  final void Function(String, String) onMerge;

  const _MergeHintCard({
    required this.hint,
    required this.clusters,
    required this.onMerge,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clusterA = clusters.where((c) => c.clusterId == hint.clusterAId).firstOrNull;
    final clusterB = clusters.where((c) => c.clusterId == hint.clusterBId).firstOrNull;

    return Card(
      color: colors.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.merge, color: colors.onTertiaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Clusters might be the same person',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onTertiaryContainer,
                    ),
                  ),
                  Text(
                    '${clusterA?.faceIds.length ?? '?'} faces + ${clusterB?.faceIds.length ?? '?'} faces '
                    '(${(hint.score * 100).toStringAsFixed(0)}% match)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onTertiaryContainer,
                    ),
                  ),
                  if (hint.reason.isNotEmpty)
                    Text(
                      hint.reason,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onTertiaryContainer,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                ],
              ),
            ),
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
  final Cluster cluster;
  final List<FaceCandidate>? candidates;
  final ZekraStore store;
  final ClusterLabel currentLabel;
  final ValueChanged<ClusterLabel> onLabelChanged;

  const _ClusterCard({
    required this.cluster,
    required this.candidates,
    required this.store,
    required this.currentLabel,
    required this.onLabelChanged,
  });

  @override
  State<_ClusterCard> createState() => _ClusterCardState();
}

class _ClusterCardState extends State<_ClusterCard> {
  // 'skip' | 'existing' | 'new'
  String _mode = 'skip';
  String? _selectedPersonUid;
  final _newNameController = TextEditingController();
  final _newRelationshipController = TextEditingController();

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
      case NewPersonLabel(name: final name, relationship: final rel):
        _mode = 'new';
        _newNameController.text = name;
        _newRelationshipController.text = rel;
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
          widget.onLabelChanged(NewPersonLabel(
            name,
            relationship: _newRelationshipController.text.trim(),
          ));
        }
      default:
        widget.onLabelChanged(SkipLabel());
    }
  }

  @override
  void dispose() {
    _newNameController.dispose();
    _newRelationshipController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cluster = widget.cluster;
    final candidates = widget.candidates;
    final people = widget.store.listPeople();

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Icon(Icons.face, size: 24, color: colors.primary),
                const SizedBox(width: 8),
                Text(
                  '${cluster.faceIds.length} faces',
                  style: theme.textTheme.titleMedium,
                ),
                if (cluster.dateRange != null) ...[
                  const Spacer(),
                  Text(
                    '${cluster.dateRange!.$1} - ${cluster.dateRange!.$2}',
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ],
            ),

            gapSmall,

            // Thumbnails
            if (cluster.representativeThumbnails.isNotEmpty) ...[
              SizedBox(
                height: 80,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: cluster.representativeThumbnails.length,
                  itemBuilder: (context, index) {
                    final path = cluster.representativeThumbnails[index];
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: File(path).existsSync()
                            ? Image.file(File(path), width: 80, height: 80, fit: BoxFit.cover)
                            : Container(
                                width: 80,
                                height: 80,
                                color: colors.surfaceContainerHighest,
                                child: Icon(Icons.face, color: colors.outlineVariant),
                              ),
                      ),
                    );
                  },
                ),
              ),
              gapSmall,
            ],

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
                  for (final person in people)
                    DropdownMenuItem(
                      value: person.uid,
                      child: Text('${person.name} (${person.relationship})'),
                    ),
                ],
                onChanged: (uid) {
                  setState(() => _selectedPersonUid = uid);
                  if (uid != null) {
                    widget.onLabelChanged(ExistingPersonLabel(uid));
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
              const SizedBox(height: 8),
              TextField(
                controller: _newRelationshipController,
                decoration: const InputDecoration(
                  labelText: 'Relationship',
                  hintText: 'e.g. Daughter',
                ),
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => _emitLabel(),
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

class _DoneView extends StatelessWidget {
  final int photoCount;
  final int clusterCount;
  final int assignedCount;
  final VoidCallback onReset;
  final VoidCallback onViewPeople;

  const _DoneView({
    required this.photoCount,
    required this.clusterCount,
    required this.assignedCount,
    required this.onReset,
    required this.onViewPeople,
  });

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
            Icon(Icons.check_circle, size: 80, color: colors.primary),
            gapMedium,
            Text('Ingest Complete', style: theme.textTheme.headlineMedium),
            gapSmall,
            Text(
              '$photoCount photos processed\n'
              '$clusterCount clusters found\n'
              '$assignedCount people assigned',
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            gapLarge,
            FilledButton.icon(
              onPressed: onReset,
              icon: const Icon(Icons.add_photo_alternate),
              label: const Text('Upload More Photos'),
            ),
            gapSmall,
            OutlinedButton.icon(
              onPressed: onViewPeople,
              icon: const Icon(Icons.people),
              label: const Text('View People'),
            ),
          ],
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
            Text('Something went wrong', style: theme.textTheme.headlineMedium),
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
              builder: (_) => _PersonFormPage(store: widget.store),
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

    return Card(
      child: Semantics(
        label: '${person.name}, ${person.relationship}',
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
          subtitle: Text(
            '${person.relationship}${memoryCount > 0 ? " · $memoryCount memories" : ""}',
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

  void _showActions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, size: 28),
              title: const Text('Edit'),
              onTap: () async {
                Navigator.pop(ctx);
                final result = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => _PersonFormPage(store: store, existing: person),
                  ),
                );
                if (result == true) onChanged();
              },
            ),
            ListTile(
              leading: Icon(Icons.delete, size: 28, color: Theme.of(context).colorScheme.error),
              title: Text('Delete', style: TextStyle(color: Theme.of(context).colorScheme.error)),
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
                  builder: (_) => _PersonFormPage(store: store, existing: person),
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
          Text(
            person.relationship,
            style: theme.textTheme.bodyLarge?.copyWith(color: colors.primary),
            textAlign: TextAlign.center,
          ),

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
                  builder: (_) => _MemoryFormPage(store: store, person: person),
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

class _PersonFormPage extends StatefulWidget {
  final ZekraStore store;
  final PersonEntity? existing;

  const _PersonFormPage({required this.store, this.existing});

  @override
  State<_PersonFormPage> createState() => _PersonFormPageState();
}

class _PersonFormPageState extends State<_PersonFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _relationshipController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _dobController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing?.name ?? '');
    _relationshipController = TextEditingController(text: widget.existing?.relationship ?? '');
    _descriptionController = TextEditingController(text: widget.existing?.description ?? '');
    _dobController = TextEditingController(text: widget.existing?.dateOfBirth ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _relationshipController.dispose();
    _descriptionController.dispose();
    _dobController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    if (widget.existing != null) {
      widget.existing!.name = _nameController.text.trim();
      widget.existing!.relationship = _relationshipController.text.trim();
      widget.existing!.description = _descriptionController.text.trim();
      widget.existing!.dateOfBirth = _dobController.text.trim().isNotEmpty
          ? _dobController.text.trim() : null;
      widget.store.putPerson(widget.existing!);
    } else {
      const uuid = Uuid();
      final person = PersonEntity(
        uid: 'p_${uuid.v4().substring(0, 12)}',
        name: _nameController.text.trim(),
        relationship: _relationshipController.text.trim(),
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
            TextFormField(
              controller: _relationshipController,
              decoration: const InputDecoration(
                labelText: 'Relationship',
                hintText: 'e.g. Daughter, Friend, Doctor',
              ),
              textCapitalization: TextCapitalization.words,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Relationship is required' : null,
            ),
            gapMedium,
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

class _MemoryFormPage extends StatefulWidget {
  final ZekraStore store;
  final PersonEntity person;

  const _MemoryFormPage({required this.store, required this.person});

  @override
  State<_MemoryFormPage> createState() => _MemoryFormPageState();
}

class _MemoryFormPageState extends State<_MemoryFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _dateController = TextEditingController();

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    const uuid = Uuid();
    final memory = MemoryEntity(
      uid: 'mem_${uuid.v4().substring(0, 12)}',
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      date: _dateController.text.trim().isNotEmpty ? _dateController.text.trim() : null,
    );
    widget.store.putMemory(memory);

    widget.person.memories.add(memory);
    widget.store.putPerson(widget.person);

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
