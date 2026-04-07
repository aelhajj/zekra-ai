"""Photo endpoints: upload, list, delete.

Photos are the primary entry point: caregiver uploads photos, face matching
clusters them into people, caregiver annotates the people.
"""

from fastapi import APIRouter, Depends, HTTPException, UploadFile

from backend.api.dependencies import get_face_embedder, get_settings, get_store
from backend.config import Settings
from backend.graph.store import GraphStore
from backend.logging import logger
from backend.models.graph import Photo
from backend.utils import new_id
from backend.vision import FaceEmbedder

router = APIRouter(prefix="/photos", tags=["photos"])

ALLOWED_IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp"}
MAX_UPLOAD_SIZE = 10 * 1024 * 1024  # 10 MB


@router.post("", status_code=201)
async def upload_photo(
    file: UploadFile,
    label: str = "Uploaded photo",
    person_id: str | None = None,
    age_era: str | None = None,
    store: GraphStore = Depends(get_store),
    settings: Settings = Depends(get_settings),
    embedder: FaceEmbedder = Depends(get_face_embedder),
) -> Photo:
    """Upload a photo. Optionally link to a person (or let face clustering assign later)."""
    if file.content_type not in ALLOWED_IMAGE_TYPES:
        raise HTTPException(400, f"Unsupported image type: {file.content_type}")

    contents = await file.read()
    if len(contents) > MAX_UPLOAD_SIZE:
        raise HTTPException(400, f"File too large (max {MAX_UPLOAD_SIZE // 1024 // 1024} MB)")

    # Save file to disk
    photo_id = new_id("ph")
    sub_dir = person_id or "unassigned"
    photo_dir = settings.photos_dir / sub_dir
    photo_dir.mkdir(parents=True, exist_ok=True)
    ext = file.filename.rsplit(".", 1)[-1] if file.filename and "." in file.filename else "jpg"
    file_path = photo_dir / f"{photo_id}.{ext}"
    with open(file_path, "wb") as f:
        f.write(contents)

    # Create photo model
    photo = Photo(
        id=photo_id,
        person_id=person_id or "",
        file_path=str(file_path.relative_to(settings.data_dir.parent)),
        label=label,
        age_era=age_era,
    )

    # Embed face
    embedding = embedder.embed(str(file_path))
    emb_list = embedding if embedding is not None else [0.0] * 512

    store.create_node("Photo", photo, drop_fields=["person_id"], extra={"embedding": emb_list})

    if embedding is not None:
        logger.info("Face embedding stored for photo %s", photo_id)
    else:
        logger.warning("No face detected in uploaded photo %s", photo_id)

    # Link to person if provided
    if person_id:
        store.get_or_raise("Person", person_id)
        store.connect("HAS_PHOTO", "Person", person_id, "Photo", photo_id)

    return photo


@router.get("")
def list_photos(
    person_id: str | None = None,
    store: GraphStore = Depends(get_store),
) -> list[dict]:
    """List photos, optionally filtered by person."""
    if person_id:
        return store.query(
            "MATCH (p:Person {id: $id})-[:HAS_PHOTO]->(ph:Photo) "
            "RETURN ph.id, ph.label, ph.file_path, ph.age_era, ph.date_taken "
            "ORDER BY ph.date_taken",
            params={"id": person_id},
        )
    return store.query(
        "MATCH (ph:Photo) RETURN ph.id, ph.label, ph.file_path, ph.age_era ORDER BY ph.label"
    )


@router.delete("/{photo_id}", status_code=204)
def delete_photo(
    photo_id: str,
    store: GraphStore = Depends(get_store),
    settings: Settings = Depends(get_settings),
) -> None:
    store.get_or_raise("Photo", photo_id)
    rows = store.query("MATCH (ph:Photo {id: $id}) RETURN ph.file_path", params={"id": photo_id})
    if rows and rows[0].get("file_path"):
        (settings.data_dir.parent / rows[0]["file_path"]).unlink(missing_ok=True)
    store.execute("MATCH (ph:Photo {id: $id}) DELETE ph", params={"id": photo_id})
