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

from backend.api.dependencies import get_ingest_graph, get_settings
from backend.api.models import IngestRequest, IngestResponse, IngestSessionResponse
from backend.config import Settings
from backend.logging import logger
from backend.pipelines.sessions import (
    get_active_session,
    get_session,
    list_sessions,
    mark_session_awaiting_review,
    mark_session_done,
    mark_session_failed,
    mark_session_start,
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


@router.post("", response_model=IngestResponse, status_code=201)
async def start_ingest(
    files: list[UploadFile],
    label: str = "",
    settings: Settings = Depends(get_settings),
    graph: CompiledStateGraph = Depends(get_ingest_graph),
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
        graph.invoke(Command(resume=req.labels), config)
    except Exception as exc:
        mark_session_failed(req.thread_id, error=str(exc))
        logger.exception("Ingest resume failed for thread %s", req.thread_id)
        raise HTTPException(500, "Ingest resume failed") from exc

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
