import '../data/zekra_store.dart';
import 'relations.dart';

/// Cosine similarity thresholds (from docs/decisions.md guardrail 2).
const confidenceHigh = 0.7;
const confidenceLow = 0.4;
const autoAssignHigh = 0.75;

/// One KG match for a query embedding.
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

/// Search ObjectBox HNSW for face matches and resolve each to a Person.
///
/// Hits below [confidenceLow] and unlabeled faces (no person link) are dropped.
List<FaceCandidate> searchByVector(
  ZekraStore store,
  List<double> queryEmbedding, {
  int topK = 3,
}) {
  final results = store.searchFaces(queryEmbedding, topK: topK, labeledOnly: true);
  final candidates = <FaceCandidate>[];

  for (final result in results) {
    // ObjectBox HNSW returns distance; similarity = 1.0 - distance.
    final score = 1.0 - result.score;

    if (score < confidenceLow) continue;

    final person = result.object.person.target;
    if (person == null) continue;
    // Patient never matches herself in the "Who's with me?" flow.
    if (person.isSelf) continue;

    candidates.add(FaceCandidate(
      personId: person.uid,
      personName: person.name,
      faceId: result.object.uid,
      score: score,
    ));
  }

  return candidates;
}

/// A face candidate enriched with KG context (profile + memories).
class CandidateContext {
  final FaceCandidate candidate;
  final String relationship;
  final String description;
  final List<Map<String, String>> memories;

  CandidateContext({
    required this.candidate,
    required this.relationship,
    required this.description,
    required this.memories,
  });

  /// Format for LLM consumption.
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
        lines.add('  - ${mem['title']}: ${mem['description']}');
      }
    }
    return lines.join('\n');
  }
}

/// Fetch KG context (profile + memories) for each candidate. The
/// `relationship` field on [CandidateContext] is a bare label
/// ("daughter", "doctor") via [describeRelationToSelf] — the agent prompt
/// composes the narrative; the patient UI wraps it via
/// [composeNarrativeRelation] at render time.
List<CandidateContext> getCandidateContext(
  ZekraStore store,
  List<FaceCandidate> candidates,
) {
  final snapshot = store.relationGraphSnapshot();
  final results = <CandidateContext>[];

  for (final c in candidates) {
    final person = store.getPersonByUid(c.personId);
    if (person == null) continue;

    final memories = store.memoriesForPerson(c.personId);
    final memoryMaps = memories.take(5).map((m) {
      return <String, String>{'title': m.title, 'description': m.description};
    }).toList();

    results.add(CandidateContext(
      candidate: c,
      relationship: describeRelationToSelf(person.uid, snapshot),
      description: person.description ?? '',
      memories: memoryMaps,
    ));
  }

  return results;
}
