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
/// Self matches are NOT filtered — a patient pointing the camera at a mirror
/// should get a "That's you" reply, and a caregiver bulk-uploading the
/// patient's own photos should see them auto-attach to the patient's node.
/// The agent layer handles the self-recognition wording.
List<FaceCandidate> searchByVector(
  ZekraStore store,
  List<double> queryEmbedding, {
  int topK = 3,
}) {
  // Oversample so dedup-per-person can collapse multiple labeled photos of
  // the same person down to one candidate while still yielding `topK`
  // *distinct* people. Without this, querying for the husband returns 3
  // FaceCandidates all resolving to him because his 3 labeled photos own
  // the top-3 nearest slots.
  final results =
      store.searchFaces(queryEmbedding, topK: topK * 5, labeledOnly: true);
  final candidates = <FaceCandidate>[];
  final seenPersonUids = <String>{};

  for (final result in results) {
    // ObjectBox HNSW with the default Euclidean metric returns squared L2
    // distance. For L2-normalized embeddings (which ArcFace + the embedder
    // produces), L2² and cosine similarity relate as:
    //   ||a - b||² = 2 - 2·cos(θ)   ⇒   cos = 1 - L2²/2
    // The previous formula treated the result as if it were cosine
    // distance, squashing scores so hard that two angles of the same
    // person (cos≈0.5, distance≈1.0) ended up at score 0.0 and fell
    // below `confidenceLow` — no candidate was ever surfaced.
    final score = 1.0 - (result.score / 2.0);

    if (score < confidenceLow) continue;

    final person = result.object.person.target;
    if (person == null) continue;
    // Dedupe: results are sorted best-first so the first hit for each
    // person is the strongest evidence — keep that, drop the rest.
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

/// One memory associated with a candidate, denormalised for rendering on
/// the patient identify card and for the agent prompt. `photoFilePath` and
/// `placeLabel` come from the optional [MemoryEntity.photo] link.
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

/// A face candidate enriched with KG context (profile + memories).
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
        final placeNote = mem.placeLabel != null ? ' [${mem.placeLabel}]' : '';
        lines.add('  - ${mem.title}: ${mem.description}$placeNote');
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
