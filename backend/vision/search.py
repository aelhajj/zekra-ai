"""Face search — query photo → ArcFace embedding → KGLite vector search → top candidates.

Returns ranked Person candidates with confidence scores for Gemma 4 reasoning.
"""

from dataclasses import dataclass

from kglite import KnowledgeGraph

from backend.graph.queries import cypher_dicts
from backend.logging import logger
from backend.models.graph import Person

# Cosine similarity thresholds (from docs/decisions.md guardrail 2)
CONFIDENCE_HIGH = 0.7  # present match warmly
CONFIDENCE_LOW = 0.4  # hedge — "this might be someone from your family"


@dataclass
class FaceCandidate:
    person_id: str
    person_name: str
    photo_id: str
    score: float

    @property
    def confidence_tier(self) -> str:
        if self.score >= CONFIDENCE_HIGH:
            return "high"
        if self.score >= CONFIDENCE_LOW:
            return "low"
        return "none"


def search_by_vector(
    kg: KnowledgeGraph,
    query_vec: list[float],
    top_k: int = 3,
) -> list[FaceCandidate]:
    """Search KG for face matches given a precomputed embedding vector.

    Caller embeds the image first via FaceEmbedder.embed(), then passes the vector here.
    Returns an empty list if no matches are above the confidence threshold.
    """
    results = kg.select("Photo").vector_search("face", query_vec, top_k=top_k)
    if not results:
        return []

    candidates = []
    for hit in results:
        photo_id = hit.get("id")
        score = float(hit.get("score", 0.0))

        if score < CONFIDENCE_LOW:
            continue

        # Resolve photo → person via HAS_PHOTO edge
        rows = cypher_dicts(
            kg,
            "MATCH (p:Person)-[:HAS_PHOTO]->(ph:Photo {id: $id}) RETURN p.id, p.name",
            params={"id": photo_id},
        )
        if not rows:
            continue

        if photo_id is None:
            logger.warning("Photo ID is None for hit: %s", hit)
            continue

        candidates.append(
            FaceCandidate(
                person_id=rows[0]["id"],
                person_name=rows[0]["name"],
                photo_id=photo_id,
                score=score,
            )
        )

    logger.info("Face search: %d candidates above threshold", len(candidates))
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
    kg: KnowledgeGraph,
    candidates: list[FaceCandidate],
) -> list[CandidateContext]:
    """Fetch KG context (profile + memories) for each candidate.

    Used by both the agent identify tool and the ingest pipeline.
    """
    results = []
    for c in candidates:
        # Profile
        rows = cypher_dicts(
            kg,
            "MATCH (p:Person {id: $id}) RETURN p.id, p.name, p.relationship, p.description, p.date_of_birth, p.notes",
            params={"id": c.person_id},
        )
        if not rows:
            continue
        person = Person(**rows[0])

        # Memories
        memories = cypher_dicts(
            kg,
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
