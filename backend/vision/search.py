"""Face search — query embedding → Kuzu HNSW vector search → ranked Person candidates.

Queries the ``face_embedding_index`` that lives on the ``FaceDetection`` node
(one row per detected face, many faces per ``Photo``) and resolves each hit
to a ``Person`` via the ``OF_PERSON`` relationship. Used by two paths:

- Patient ``/identify`` — one query embedding against the whole labeled set,
  returning ranked candidates for Gemma to reason over.
- Ingest graph ``match`` node — per-face queries (``labeled_only=True``) to
  populate per-face candidate lists for the ``auto_assign`` and
  ``await_review`` nodes.

The ``labeled_only`` flag is a safety parameter: the HNSW index contains
*every* ``FaceDetection``, labeled or not (because unlabeled faces still get
clustered for review). Requiring an ``OF_PERSON`` edge ensures that a
stranded face from a paused session can never surface as a match candidate.
"""

from dataclasses import dataclass

from backend.graph.store import GraphStore
from backend.logging import logger
from backend.models.graph import Person

# Cosine similarity thresholds (from docs/decisions.md guardrail 2)
CONFIDENCE_HIGH = 0.7  # patient /identify path: present match warmly
CONFIDENCE_LOW = 0.4  # patient /identify path: hedge — "this might be someone from your family"
AUTO_ASSIGN_HIGH = 0.75  # ingestion auto_assign: tighter than CONFIDENCE_HIGH because
# ingestion matches against the full labeled face set (not a single profile photo per
# subject), so a false positive would silently mislabel a face with no caregiver review


@dataclass
class FaceCandidate:
    """One KG match for a query embedding.

    ``face_id`` is the ``FaceDetection`` node the HNSW index pointed at, not
    the query face — callers use it for traceability (e.g., "this match came
    from photo X's face 3, which is tagged to Person Y").
    """

    person_id: str
    person_name: str
    face_id: str
    score: float

    @property
    def confidence_tier(self) -> str:
        if self.score >= CONFIDENCE_HIGH:
            return "high"
        if self.score >= CONFIDENCE_LOW:
            return "low"
        return "none"


def search_by_vector(
    store: GraphStore,
    query_vec: list[float],
    top_k: int = 3,
    labeled_only: bool = True,
) -> list[FaceCandidate]:
    """Search the KG for face matches given a precomputed embedding vector.

    Uses Kuzu's HNSW vector index on ``FaceDetection.embedding`` (cosine
    distance). Each hit is resolved to a ``Person`` via ``OF_PERSON``.
    Hits below ``CONFIDENCE_LOW`` and hits with no ``OF_PERSON`` edge (i.e.
    unlabeled faces) are dropped.

    Parameters
    ----------
    labeled_only
        When ``True`` (default), only matches that resolve to a ``Person``
        through ``OF_PERSON`` are returned. This is the safety-critical
        default — unlabeled faces in the HNSW index must never surface as
        patient-facing candidates. ``labeled_only=False`` has no current
        caller and is not implemented; add it when a use case lands.
    """
    if not labeled_only:
        raise NotImplementedError(
            "search_by_vector with labeled_only=False has no current caller. "
            "Implement the OPTIONAL MATCH branch + nullable person fields "
            "when a feature actually needs unlabeled matches."
        )

    hits = store.query(
        "CALL QUERY_VECTOR_INDEX('FaceDetection', 'face_embedding_index', $query, $k) "
        "RETURN node.id, distance",
        {"query": query_vec, "k": top_k},
    )

    candidates: list[FaceCandidate] = []
    for hit in hits:
        face_id = hit["id"]
        score = 1.0 - float(hit["distance"])  # cosine distance → similarity

        if score < CONFIDENCE_LOW:
            continue

        # Resolve FaceDetection → Person via OF_PERSON. Unlabeled faces have
        # no edge and are silently dropped, which is exactly the labeled_only
        # guarantee — no extra filter needed.
        rows = store.query(
            "MATCH (fd:FaceDetection {id: $id})-[:OF_PERSON]->(p:Person) RETURN p.id, p.name",
            params={"id": face_id},
        )
        if not rows:
            continue

        candidates.append(
            FaceCandidate(
                person_id=rows[0]["id"],
                person_name=rows[0]["name"],
                face_id=face_id,
                score=score,
            )
        )

    logger.info("Face search: %d candidate(s) above threshold", len(candidates))
    return candidates


@dataclass
class CandidateContext:
    """A face candidate enriched with KG context (profile + memories)."""

    candidate: FaceCandidate
    relationship: str
    description: str
    memories: list[dict]  # [{title, description}]

    def to_prompt_str(self) -> str:
        """Format for LLM consumption."""
        lines = [
            f"Match: {self.candidate.person_name} ({self.relationship})",
            f"Confidence: {self.candidate.confidence_tier} (score: {self.candidate.score:.2f})",
        ]
        if self.description:
            lines.append(f"Description: {self.description}")
        if self.memories:
            lines.append("Shared memories:")
            for mem in self.memories:
                lines.append(f"  - {mem['title']}: {mem['description']}")
        return "\n".join(lines)


def get_candidate_context(
    store: GraphStore,
    candidates: list[FaceCandidate],
) -> list[CandidateContext]:
    """Fetch KG context (profile + memories) for each candidate."""
    results = []
    for c in candidates:
        rows = store.query(
            "MATCH (p:Person {id: $id}) RETURN p.id, p.name, p.relationship, p.description, p.date_of_birth, p.notes",
            params={"id": c.person_id},
        )
        if not rows:
            continue
        person = Person(**rows[0])

        memories = store.query(
            "MATCH (p:Person {id: $id})-[:HAS_MEMORY]->(m:Memory) "
            "RETURN m.title, m.description LIMIT 5",
            params={"id": c.person_id},
        )

        results.append(
            CandidateContext(
                candidate=c,
                relationship=person.relationship,
                description=person.description or "",
                memories=memories,
            )
        )

    return results
