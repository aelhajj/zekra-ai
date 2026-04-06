"""Identify endpoint: upload a photo → face match → return candidates.

Core patient flow: "who is this person?"
"""

import tempfile

from fastapi import APIRouter, Depends, HTTPException, UploadFile
from kglite import KnowledgeGraph

from backend.api.dependencies import get_face_embedder, get_kg
from backend.api.models import IdentifyCandidate, IdentifyResponse
from backend.vision import FaceEmbedder
from backend.vision.search import search_faces

router = APIRouter(tags=["identify"])

ALLOWED_IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp"}
MAX_UPLOAD_SIZE = 10 * 1024 * 1024  # 10 MB


@router.post("/identify", response_model=IdentifyResponse)
async def identify(
    file: UploadFile,
    kg: KnowledgeGraph = Depends(get_kg),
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

    # Write to temp file for face embedding (InsightFace needs a file path)
    suffix = ".jpg" if file.content_type == "image/jpeg" else ".png"
    with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as tmp:
        tmp.write(contents)
        tmp_path = tmp.name

    candidates = search_faces(kg, embedder, tmp_path)

    return IdentifyResponse(
        face_detected=len(candidates) > 0 or embedder.embed(tmp_path) is not None,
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
