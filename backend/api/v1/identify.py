"""Identify endpoint: upload a photo → face match → return candidates.

Core patient flow: "who is this person?"
Photo is embedded in memory and discarded — never stored to disk (privacy).
"""

from fastapi import APIRouter, Depends, HTTPException, UploadFile

from backend.api.dependencies import get_face_embedder, get_store
from backend.api.models import IdentifyCandidate, IdentifyResponse
from backend.graph.store import GraphStore
from backend.vision import FaceEmbedder
from backend.vision.search import search_by_vector

router = APIRouter(tags=["identify"])

ALLOWED_IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp"}
MAX_UPLOAD_SIZE = 10 * 1024 * 1024  # 10 MB


@router.post("/identify", response_model=IdentifyResponse)
async def identify(
    file: UploadFile,
    store: GraphStore = Depends(get_store),
    embedder: FaceEmbedder = Depends(get_face_embedder),
) -> IdentifyResponse:
    """Upload a photo to identify a person via face matching.

    Returns ranked candidates with confidence scores. The frontend (or Gemma 4)
    uses these candidates + KG context to present a warm narrative.
    """
    if file.content_type not in ALLOWED_IMAGE_TYPES:
        raise HTTPException(400, f"Unsupported image type: {file.content_type}")

    contents = await file.read()
    if len(contents) > MAX_UPLOAD_SIZE:
        raise HTTPException(400, f"File too large (max {MAX_UPLOAD_SIZE // 1024 // 1024} MB)")

    vec = embedder.embed_bytes(contents)
    face_detected = vec is not None
    candidates = search_by_vector(store, vec) if vec else []

    return IdentifyResponse(
        face_detected=face_detected,
        candidates=[
            IdentifyCandidate(
                person_id=c.person_id,
                person_name=c.person_name,
                photo_id=c.photo_id,
                score=round(c.score, 4),
                confidence=c.confidence_tier,
            )
            for c in candidates
        ],
    )
