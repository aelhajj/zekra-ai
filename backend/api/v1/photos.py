"""Photo annotation endpoints."""

from fastapi import APIRouter, Depends, HTTPException

from backend.api.dependencies import get_store
from backend.api.models import PhotoDetailResponse, PhotoUpdate, FaceInPhoto
from backend.graph.store import GraphStore

router = APIRouter(prefix="/photos", tags=["photos"])


@router.put("/{photo_id}", response_model=PhotoDetailResponse)
def update_photo(
    photo_id: str,
    body: PhotoUpdate,
    store: GraphStore = Depends(get_store),
) -> PhotoDetailResponse:
    """Update photo annotations (caption, location, occasion)."""
    # Check photo exists
    rows = store.query(
        "MATCH (p:Photo {id: $id}) RETURN p.id AS id",
        {"id": photo_id},
    )
    if not rows:
        raise HTTPException(404, f"Photo {photo_id} not found")

    # Update only provided fields
    updates: list[str] = []
    params: dict = {"id": photo_id}
    if body.caption is not None:
        updates.append("p.caption = $caption")
        params["caption"] = body.caption
    if body.location is not None:
        updates.append("p.location = $location")
        params["location"] = body.location
    if body.occasion is not None:
        updates.append("p.occasion = $occasion")
        params["occasion"] = body.occasion

    if updates:
        store.execute(
            f"MATCH (p:Photo {{id: $id}}) SET {', '.join(updates)}",
            params,
        )

    # Return updated photo with faces
    rows = store.query(
        "MATCH (p:Photo {id: $id}) "
        "OPTIONAL MATCH (p)-[:HAS_FACE]->(fd:FaceDetection) "
        "OPTIONAL MATCH (fd)-[:OF_PERSON]->(per:Person) "
        "RETURN p.file_path AS file_path, p.caption AS caption, "
        "p.location AS location, p.occasion AS occasion, "
        "p.date_taken AS date_taken, "
        "fd.id AS face_id, fd.thumbnail_path AS thumbnail_path, "
        "per.id AS person_id, per.name AS person_name",
        {"id": photo_id},
    )

    faces: list[FaceInPhoto] = []
    for row in rows:
        if row.get("face_id"):
            faces.append(
                FaceInPhoto(
                    face_id=row["face_id"],
                    person_id=row.get("person_id"),
                    person_name=row.get("person_name"),
                    thumbnail_path=row.get("thumbnail_path", ""),
                )
            )

    first = rows[0]
    return PhotoDetailResponse(
        photo_id=photo_id,
        file_path=first.get("file_path", ""),
        caption=first.get("caption") or "",
        location=first.get("location") or "",
        occasion=first.get("occasion") or "",
        date_taken=first.get("date_taken"),
        faces=faces,
    )
