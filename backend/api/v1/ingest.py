"""Ingest endpoints: upload photos for batch face processing + caregiver review.

Two flows through one endpoint pair:

1. **Start** — ``POST /ingest`` with photo files. Saves to disk, runs the
   ingest graph, returns either ``done`` (all auto-assigned) or
   ``awaiting_review`` with the interrupt payload (clusters, merge hints,
   match candidates).
2. **Resume** — ``POST /ingest/review`` with ``{thread_id, labels}``.
   Feeds caregiver labels back via ``Command(resume=...)`` to finish the
   graph run.

Listing — ``GET /ingest/sessions`` returns recent sessions for the UI.
"""

from fastapi import APIRouter, Depends, HTTPException, UploadFile
from langgraph.graph.state import CompiledStateGraph
from langgraph.types import Command

from backend.api.dependencies import get_ingest_graph, get_settings, get_store
from backend.api.models import (
    FaceInPhoto,
    IdentifyCandidate,
    IngestRequest,
    IngestResponse,
    IngestSessionResponse,
    PhotoDetailResponse,
    SessionClusterResponse,
    SessionDetailResponse,
)
from backend.config import Settings
from backend.graph.store import GraphStore
from backend.logging import logger
from backend.pipelines.sessions import (
    get_active_session,
    get_session,
    get_session_clusters,
    list_sessions,
    mark_session_awaiting_review,
    mark_session_done,
    mark_session_failed,
    mark_session_start,
    save_session_clusters,
)
from backend.utils import new_id

router = APIRouter(prefix="/ingest", tags=["ingest"])

ALLOWED_IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp"}
MAX_UPLOAD_SIZE = 10 * 1024 * 1024  # 10 MB


def _extract_review_payload(graph: CompiledStateGraph, config: dict) -> dict | None:
    """Pull the interrupt payload from graph state, if present."""
    state = graph.get_state(config)
    if not (state.tasks and any(t.interrupts for t in state.tasks)):
        return None
    for task in state.tasks:
        for intr in task.interrupts:
            return intr.value
    return None


def _save_results(
    graph: CompiledStateGraph, config: dict, thread_id: str, store: GraphStore
) -> None:
    """Persist cluster results from the final graph state."""
    state = graph.get_state(config)
    if not state.values:
        return
    vals = state.values
    save_session_clusters(
        thread_id=thread_id,
        clusters=vals.get("clusters", []),
        labels=vals.get("labels", {}),
        detections=vals.get("detections", []),
        auto_assigned=vals.get("auto_assigned", []),
        matches=vals.get("matches", {}),
        store=store,
    )


@router.post("", response_model=IngestResponse, status_code=201)
async def start_ingest(
    files: list[UploadFile],
    label: str = "",
    settings: Settings = Depends(get_settings),
    graph: CompiledStateGraph = Depends(get_ingest_graph),
    store: GraphStore = Depends(get_store),
) -> IngestResponse:
    """Upload 1..N photos to start a new ingest run.

    Saves files to ``data/photos/ingest/{thread_id}/``, then runs the
    ingest graph. If any faces need caregiver review, the response
    includes the review payload (clusters + candidates).
    """
    if active := get_active_session():
        raise HTTPException(
            409,
            f"An ingest session is already awaiting review (thread {active.thread_id}). "
            "Resume or discard it before starting a new one.",
        )

    # Validate and save files to disk
    photos_in: list[dict] = []
    thread_id = new_id("ingest")
    upload_dir = settings.photos_dir / "ingest" / thread_id
    upload_dir.mkdir(parents=True, exist_ok=True)

    for file in files:
        if file.content_type not in ALLOWED_IMAGE_TYPES:
            raise HTTPException(400, f"Unsupported image type: {file.content_type}")
        contents = await file.read()
        if len(contents) > MAX_UPLOAD_SIZE:
            raise HTTPException(400, f"File too large (max {MAX_UPLOAD_SIZE // 1024 // 1024} MB)")

        ext = file.filename.rsplit(".", 1)[-1] if file.filename and "." in file.filename else "jpg"
        dest = upload_dir / f"{new_id('ph')}.{ext}"
        dest.write_bytes(contents)
        photos_in.append({"path": str(dest), "label": label or file.filename or ""})

    config = {"configurable": {"thread_id": thread_id}}
    mark_session_start(thread_id, photo_count=len(photos_in))

    try:
        graph.invoke({"photos_in": photos_in}, config)
    except Exception as exc:
        mark_session_failed(thread_id, error=str(exc))
        logger.exception("Ingest graph failed for thread %s", thread_id)
        raise HTTPException(500, "Ingest pipeline failed") from exc

    review = _extract_review_payload(graph, config)
    if review:
        mark_session_awaiting_review(thread_id)
        return IngestResponse(
            thread_id=thread_id,
            status="awaiting_review",
            photo_count=len(photos_in),
            review_payload=review,
        )

    _save_results(graph, config, thread_id, store)
    mark_session_done(thread_id)
    return IngestResponse(
        thread_id=thread_id,
        status="done",
        photo_count=len(photos_in),
    )


@router.post("/review", response_model=IngestResponse)
async def resume_ingest(
    req: IngestRequest,
    graph: CompiledStateGraph = Depends(get_ingest_graph),
    store: GraphStore = Depends(get_store),
) -> IngestResponse:
    """Resume a paused ingest session with caregiver labels."""
    session = get_session(req.thread_id)
    if not session:
        raise HTTPException(404, f"No ingest session with thread_id={req.thread_id}")
    if session.status != "awaiting_review":
        raise HTTPException(
            409, f"Session is '{session.status}', not 'awaiting_review'"
        )

    config = {"configurable": {"thread_id": req.thread_id}}

    try:
        graph.invoke(
            Command(resume={"merges": req.merges, "labels": req.labels}), config
        )
    except Exception as exc:
        mark_session_failed(req.thread_id, error=str(exc))
        logger.exception("Ingest resume failed for thread %s", req.thread_id)
        raise HTTPException(500, "Ingest resume failed") from exc

    _save_results(graph, config, req.thread_id, store)
    mark_session_done(req.thread_id)
    return IngestResponse(
        thread_id=req.thread_id,
        status="done",
        photo_count=session.photo_count,
    )


@router.get("/sessions", response_model=list[IngestSessionResponse])
def get_sessions(limit: int = 50) -> list[IngestSessionResponse]:
    """List recent ingest sessions (newest first)."""
    return [
        IngestSessionResponse(
            thread_id=s.thread_id,
            status=s.status,
            created_at=s.created_at.isoformat(),
            updated_at=s.updated_at.isoformat(),
            photo_count=s.photo_count,
            error=s.error,
        )
        for s in list_sessions(limit)
    ]


@router.get("/sessions/{thread_id}/review", response_model=IngestResponse)
def get_review_payload(
    thread_id: str,
    graph: CompiledStateGraph = Depends(get_ingest_graph),
) -> IngestResponse:
    """Retrieve the review payload for a paused ingest session.

    Used when the caregiver navigates back to an ``awaiting_review`` session
    (e.g. after closing the browser). Reads the interrupt payload from the
    LangGraph checkpoint — the same data that ``POST /ingest`` returned when
    the graph first paused.
    """
    session = get_session(thread_id)
    if not session:
        raise HTTPException(404, f"No ingest session with thread_id={thread_id}")
    if session.status != "awaiting_review":
        raise HTTPException(409, f"Session is '{session.status}', not 'awaiting_review'")

    config = {"configurable": {"thread_id": thread_id}}
    review = _extract_review_payload(graph, config)
    if not review:
        raise HTTPException(500, "Session is awaiting_review but no interrupt payload found")

    return IngestResponse(
        thread_id=thread_id,
        status="awaiting_review",
        photo_count=session.photo_count,
        review_payload=review,
    )


@router.get("/sessions/{thread_id}", response_model=SessionDetailResponse)
def get_session_detail(
    thread_id: str,
    store: GraphStore = Depends(get_store),
) -> SessionDetailResponse:
    """Full detail view for a completed ingest session."""
    session = get_session(thread_id)
    if not session:
        raise HTTPException(404, f"No ingest session with thread_id={thread_id}")

    # Load clusters from SQLite
    cluster_rows = get_session_clusters(thread_id)
    clusters = [
        SessionClusterResponse(
            cluster_id=c["cluster_id"],
            thumbnails=c["thumbnails"],
            face_count=c["face_count"],
            date_range=tuple(c["date_range"]) if c["date_range"] else None,
            candidates=[IdentifyCandidate(**cand) for cand in c["candidates"]],
            label=c["label"],
            person_id=c["person_id"],
            person_name=c["person_name"],
            photo_ids=c["photo_ids"],
        )
        for c in cluster_rows
    ]

    # Collect unique photo_ids across all clusters
    all_photo_ids: set[str] = set()
    for c in cluster_rows:
        all_photo_ids.update(c["photo_ids"])

    # Load photos from Kuzu with their face detections + person assignments
    photos: list[PhotoDetailResponse] = []
    for photo_id in sorted(all_photo_ids):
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
        if not rows:
            continue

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
        photos.append(
            PhotoDetailResponse(
                photo_id=photo_id,
                file_path=first.get("file_path", ""),
                caption=first.get("caption") or "",
                location=first.get("location") or "",
                occasion=first.get("occasion") or "",
                date_taken=first.get("date_taken"),
                faces=faces,
            )
        )

    return SessionDetailResponse(
        thread_id=session.thread_id,
        status=session.status,
        created_at=session.created_at.isoformat(),
        updated_at=session.updated_at.isoformat(),
        photo_count=session.photo_count,
        clusters=clusters,
        photos=photos,
    )
