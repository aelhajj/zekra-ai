import '../data/zekra_store.dart';
import 'relations.dart';

/// Cosine similarity thresholds (docs/decisions.md guardrail 2).
const confidenceHigh = 0.7;
const confidenceLow = 0.4;
const autoAssignHigh = 0.75;

class FaceCandidate {
  final String personId;
  final String personName;
  final String faceId;
  final double score;

  FaceCandidate({
    required this.personId,
    required this.personName,
    required this.faceId,
    required this.score,
  });

  String get confidenceTier {
    if (score >= confidenceHigh) return 'high';
    if (score >= confidenceLow) return 'low';
    return 'none';
  }
}

/// Search ObjectBox HNSW and resolve each hit to a Person. Self matches are
/// NOT filtered — a mirror/selfie should still resolve; the agent layer
/// handles self-recognition wording.
List<FaceCandidate> searchByVector(
  ZekraStore store,
  List<double> queryEmbedding, {
  int topK = 3,
}) {
  // Oversample so per-person dedupe still yields topK *distinct* people —
  // without this, a person with N labeled photos owns the top-N slots.
  final results =
      store.searchFaces(queryEmbedding, topK: topK * 5, labeledOnly: true);
  final candidates = <FaceCandidate>[];
  final seenPersonUids = <String>{};

  for (final result in results) {
    // ObjectBox HNSW returns squared L2 distance. For L2-normalized
    // embeddings: cos = 1 - L2²/2.
    final score = 1.0 - (result.score / 2.0);

    if (score < confidenceLow) continue;

    final person = result.object.person.target;
    if (person == null) continue;
    if (!seenPersonUids.add(person.uid)) continue;

    candidates.add(FaceCandidate(
      personId: person.uid,
      personName: person.name,
      faceId: result.object.uid,
      score: score,
    ));
    if (candidates.length >= topK) break;
  }

  return candidates;
}

class MemoryDisplay {
  final String title;
  final String description;
  final String? date;
  final String? photoFilePath;
  final String? placeLabel;

  const MemoryDisplay({
    required this.title,
    required this.description,
    this.date,
    this.photoFilePath,
    this.placeLabel,
  });
}

class CandidateContext {
  final FaceCandidate candidate;
  final String relationship;
  final String description;
  final List<MemoryDisplay> memories;

  CandidateContext({
    required this.candidate,
    required this.relationship,
    required this.description,
    required this.memories,
  });

  String toPromptString() {
    final lines = [
      'Match: ${candidate.personName} ($relationship)',
      'Confidence: ${candidate.confidenceTier} (score: ${candidate.score.toStringAsFixed(2)})',
    ];
    if (description.isNotEmpty) {
      lines.add('Description: $description');
    }
    if (memories.isNotEmpty) {
      lines.add('Shared memories:');
      for (final mem in memories) {
        final placeNote = mem.placeLabel != null ? ' [${mem.placeLabel}]' : '';
        lines.add('  - ${mem.title}: ${mem.description}$placeNote');
      }
    }
    return lines.join('\n');
  }
}

List<CandidateContext> getCandidateContext(
  ZekraStore store,
  List<FaceCandidate> candidates,
) {
  final snapshot = store.relationGraphSnapshot();
  final results = <CandidateContext>[];

  for (final c in candidates) {
    final person = store.getPersonByUid(c.personId);
    if (person == null) continue;

    // Latest first so downstream .take(N) lands the most recent memories.
    final memories = store.memoriesForPerson(c.personId).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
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

    results.add(CandidateContext(
      candidate: c,
      relationship: describeRelationToSelf(person.uid, snapshot),
      description: person.description ?? '',
      memories: memoryDisplays,
    ));
  }

  return results;
}
