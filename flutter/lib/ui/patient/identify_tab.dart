import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../vision/face_search.dart';
import '../../vision/relations.dart';
import '../shared/theme.dart';

class IdentifyTab extends StatefulWidget {
  const IdentifyTab({super.key});

  @override
  State<IdentifyTab> createState() => _IdentifyTabState();
}

class _IdentifyTabState extends State<IdentifyTab> {
  final _picker = ImagePicker();
  String? _imagePath;
  bool _loading = false;
  List<CandidateContext>? _results;
  String? _errorMessage;

  Future<void> _pickImage(ImageSource source) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return;

    setState(() {
      _imagePath = picked.path;
      _loading = true;
      _results = null;
      _errorMessage = null;
    });

    try {
      await _identifyFace(picked.path);
    } catch (e) {
      setState(() => _errorMessage = "Zekra couldn't see this photo clearly. "
          'Try another one with the face well-lit.');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _identifyFace(String imagePath) async {
    final store = ZekraStore(objectboxStore);

    // Step 1: Get face embedding from the image via ONNX ArcFace
    final embedding = await faceEmbedder.embed(imagePath);

    if (embedding == null) {
      // No face detected or ONNX model not loaded
      // Fall back to showing first person (useful for demo/testing)
      final people = store.listPeople();
      if (people.isEmpty) {
        setState(() => _errorMessage = 'No family added yet. '
            'Your caregiver can add photos of the people you love.');
        return;
      }

      final person = people.first;
      final memories = store.memoriesForPerson(person.uid);
      final memoryDisplays = memories.take(5).map((m) {
        final photo = m.photo.target;
        return MemoryDisplay(
          title: m.title,
          description: m.description,
          date: m.date,
          photoFilePath: photo?.filePath,
          placeLabel: photo?.place.target?.label,
        );
      }).toList();

      final relation = describeRelationToSelf(person.uid, store.relationGraphSnapshot());
      setState(() {
        _results = [
          CandidateContext(
            candidate: FaceCandidate(
              personId: person.uid,
              personName: person.name,
              faceId: 'demo',
              score: 0.0,
            ),
            relationship: relation,
            description: person.description ?? '',
            memories: memoryDisplays,
          ),
        ];
        _errorMessage = 'Face model not loaded — showing demo result.';
      });
      return;
    }

    // Step 2: Search HNSW index for matching faces
    final candidates = searchByVector(store, embedding, topK: 3);

    if (candidates.isEmpty) {
      setState(() => _errorMessage = "Zekra doesn't know this person yet. "
          'Your caregiver can add their photos so you can remember them together.');
      return;
    }

    // Step 3: Get full context (profile + memories) for each candidate
    final results = getCandidateContext(store, candidates);

    setState(() {
      _results = results;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return SafeArea(
      child: SingleChildScrollView(
        padding: edgeInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            gapMedium,
            Text(
              "Let's see who's with you",
              style: theme.textTheme.headlineLarge,
              textAlign: TextAlign.center,
            ),
            gapSmall,
            Text(
              'Take a photo and Zekra will help',
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            gapLarge,

            // Photo capture buttons
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: 'Take a photo with camera',
                    child: FilledButton.icon(
                      onPressed: _loading ? null : () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt, size: 28),
                      label: const Text('Camera'),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Semantics(
                    label: 'Choose a photo from gallery',
                    child: OutlinedButton.icon(
                      onPressed: _loading ? null : () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library, size: 28),
                      label: const Text('Gallery'),
                    ),
                  ),
                ),
              ],
            ),
            gapLarge,

            // Selected image preview
            if (_imagePath != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.file(
                  File(_imagePath!),
                  height: 280,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
              gapMedium,
            ],

            // Loading indicator
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                  child: Column(
                    children: [
                      CircularProgressIndicator(),
                      gapMedium,
                      Text('Looking…'),
                    ],
                  ),
                ),
              ),

            // Error state
            if (_errorMessage != null)
              Card(
                color: colors.errorContainer,
                child: Padding(
                  padding: edgeInsets,
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, color: colors.onErrorContainer, size: 28),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: theme.textTheme.bodyLarge?.copyWith(color: colors.onErrorContainer),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Results
            if (_results != null && _results!.isNotEmpty) ...[
              for (final result in _results!) _PersonResultCard(context: result),
            ],

            // Empty state (no image selected yet)
            if (_imagePath == null && !_loading)
              Padding(
                padding: const EdgeInsets.only(top: 48),
                child: Column(
                  children: [
                    Icon(Icons.face, size: 80, color: colors.outlineVariant),
                    gapMedium,
                    Text(
                      'Point the camera at the person\nand Zekra will tell you about them',
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(color: colors.onSurfaceVariant),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Wraps a bare [describeRelationToSelf] label into the patient-facing
/// "your X" form. Hides the meaningless `'unknown'` / `'family'` placeholders
/// so they don't render as awkward labels.
String _narrativeRelation(String label) {
  if (label.isEmpty || label == 'unknown' || label == 'you') return '';
  if (label == 'family') return 'family';
  return 'your $label';
}

class _PersonResultCard extends StatelessWidget {
  final CandidateContext context;
  const _PersonResultCard({required this.context});

  @override
  Widget build(BuildContext buildContext) {
    final theme = Theme.of(buildContext);
    final colors = theme.colorScheme;
    final candidate = context.candidate;

    return Card(
      child: Padding(
        padding: edgeInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Person header
            Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: colors.primaryContainer,
                  child: Text(
                    candidate.personName.isNotEmpty ? candidate.personName[0].toUpperCase() : '?',
                    style: theme.textTheme.headlineLarge?.copyWith(color: colors.onPrimaryContainer),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        label: 'This person is ${candidate.personName}',
                        child: Text(candidate.personName, style: theme.textTheme.headlineMedium),
                      ),
                      Text(
                        _narrativeRelation(context.relationship),
                        style: theme.textTheme.bodyLarge?.copyWith(color: colors.primary),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            if (context.description.isNotEmpty) ...[
              gapMedium,
              Text(context.description, style: theme.textTheme.bodyLarge),
            ],

            // Memories section
            if (context.memories.isNotEmpty) ...[
              gapLarge,
              Text('Shared memories', style: theme.textTheme.titleMedium),
              gapSmall,
              for (final memory in context.memories) ...[
                _MemoryTile(memory: memory),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _MemoryTile extends StatelessWidget {
  final MemoryDisplay memory;
  const _MemoryTile({required this.memory});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final placeLabel = memory.placeLabel;
    final date = memory.date;
    final photoFilePath = memory.photoFilePath;

    final subtitleParts = <String>[
      if (date != null && date.isNotEmpty) date,
      if (placeLabel != null && placeLabel.isNotEmpty) placeLabel,
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        label: 'Memory: ${memory.title}. ${memory.description}',
        child: Container(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (photoFilePath != null)
                AspectRatio(
                  aspectRatio: 4 / 3,
                  child: Image.file(File(photoFilePath), fit: BoxFit.cover),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(memory.title, style: theme.textTheme.titleMedium),
                    if (subtitleParts.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitleParts.join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (memory.description.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(memory.description, style: theme.textTheme.bodyMedium),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
