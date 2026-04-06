"""Face search — query photo → ArcFace embedding → KGLite vector search → top candidates.

Returns ranked Person candidates with confidence scores for Gemma 4 reasoning.
"""

from dataclasses import dataclass

from kglite import KnowledgeGraph

from backend.logging import logger
from backend.vision import FaceEmbedder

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


def search_faces(
    kg: KnowledgeGraph,
    embedder: FaceEmbedder,
    image_path: str,
    top_k: int = 3,
) -> list[FaceCandidate]:
    """Detect face in image, embed it, and return top matching candidates from the KG.

    Returns an empty list if no face is detected or no embeddings are stored yet.
    """
    query_vec = embedder.embed(image_path)
    if query_vec is None:
        logger.warning("No face detected in query image: %s", image_path)
        return []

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
        rows = kg.cypher(
            "MATCH (p:Person)-[:HAS_PHOTO]->(ph:Photo {id: $id}) RETURN p.id, p.name",
            params={"id": photo_id},
        )
        df = rows.to_df()
        if df.empty:
            continue

        df.columns = [c.rsplit(".", 1)[-1] if "." in c else c for c in df.columns]
        row = df.to_dict(orient="records")[0]

        candidates.append(
            FaceCandidate(
                person_id=row["id"],
                person_name=row["name"],
                photo_id=photo_id,
                score=score,
            )
        )

    logger.info("Face search: %d candidates above threshold", len(candidates))
    return candidates
