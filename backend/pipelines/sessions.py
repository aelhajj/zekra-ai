"""Ingest session registry.

Tracks the lifecycle of each photo-ingest run in a small sqlite table that
lives alongside (but is independent of) LangGraph's checkpointer. Separating
session state from LangGraph internals gives us:

- A stable hot path — ``get_active_session()`` is a single indexed read
  against our own table, never touches LangGraph's ``checkpoints`` / ``writes``
  tables.
- A clean semantic boundary — a row exists means "this thread has an
  ingest run associated with it"; interpretation of LangGraph's internal
  ``__interrupt__`` channel convention is confined to ``reconcile_on_startup``.
- Space for metadata (``photo_count``, ``error``, timestamps) that would be
  annoying to derive from checkpoint state.

State machine::

    [none] --POST /ingest--> running
    running --graph interrupts--> awaiting_review
    running --graph ends--> done
    running --exception--> failed
    awaiting_review --POST /ingest resume--> running
    (on process restart) running --has pending interrupt--> awaiting_review
    (on process restart) running --no pending interrupt--> failed

Only ``awaiting_review`` is visible through ``get_active_session()`` — that
is the state the caregiver UI cares about. ``running`` belongs to an in-flight
HTTP request; ``done`` and ``failed`` are history.
"""

import datetime as dt
import json
import sqlite3
from dataclasses import dataclass
from functools import lru_cache

from backend.llm.checkpointer import CHECKPOINT_DB_PATH, get_checkpointer
from backend.logging import logger

# Status values — module constants rather than an enum to keep things
# serialization-friendly (status goes straight into/out of a TEXT column).
STATUS_RUNNING = "running"
STATUS_AWAITING_REVIEW = "awaiting_review"
STATUS_DONE = "done"
STATUS_FAILED = "failed"

_SESSIONS_SCHEMA = """
CREATE TABLE IF NOT EXISTS ingest_sessions (
    thread_id    TEXT PRIMARY KEY,
    status       TEXT NOT NULL,
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    photo_count  INTEGER NOT NULL,
    error        TEXT
)
"""

_CLUSTERS_SCHEMA = """
CREATE TABLE IF NOT EXISTS session_clusters (
    cluster_id   TEXT PRIMARY KEY,
    thread_id    TEXT NOT NULL,
    thumbnails   TEXT NOT NULL,
    face_count   INTEGER NOT NULL,
    date_range   TEXT,
    candidates   TEXT,
    label        TEXT NOT NULL,
    person_id    TEXT,
    person_name  TEXT,
    photo_ids    TEXT
)
"""


@dataclass(frozen=True)
class IngestSession:
    """One row from the ``ingest_sessions`` table."""

    thread_id: str
    status: str
    created_at: dt.datetime
    updated_at: dt.datetime
    photo_count: int
    error: str | None = None


@lru_cache(maxsize=1)
def _connection() -> sqlite3.Connection:
    """Lazy singleton connection to the same sqlite file the checkpointer uses.

    Each module opens its own connection rather than sharing one, to avoid
    interleaving with LangGraph's own transaction management. SQLite handles
    multi-connection access to one file via file-level locking.
    """
    connection = sqlite3.connect(str(CHECKPOINT_DB_PATH), check_same_thread=False)
    connection.row_factory = sqlite3.Row
    connection.execute(_SESSIONS_SCHEMA)
    connection.execute(_CLUSTERS_SCHEMA)
    connection.commit()
    return connection


def _row_to_session(row: sqlite3.Row) -> IngestSession:
    return IngestSession(
        thread_id=row["thread_id"],
        status=row["status"],
        created_at=dt.datetime.fromisoformat(row["created_at"]),
        updated_at=dt.datetime.fromisoformat(row["updated_at"]),
        photo_count=row["photo_count"],
        error=row["error"],
    )


# --- Hot path (request-scoped reads/writes) ---


def get_active_session() -> IngestSession | None:
    """Return the single session awaiting caregiver review, if any.

    Only ``awaiting_review`` rows are considered active from the caregiver's
    perspective. ``running`` rows belong to an in-flight request; ``done`` and
    ``failed`` rows are history. Used internally by the ``POST /ingest``
    handler to enforce at-most-one-awaiting-review before starting a new run.
    """
    row = (
        _connection()
        .execute(
            "SELECT * FROM ingest_sessions WHERE status = ? LIMIT 1",
            (STATUS_AWAITING_REVIEW,),
        )
        .fetchone()
    )
    return _row_to_session(row) if row else None


def list_sessions(limit: int = 50) -> list[IngestSession]:
    """Return recent sessions ordered newest first, regardless of status.

    Powers ``GET /api/v1/ingest/sessions`` so the caregiver UI can show
    "you have 1 pending review, uploaded batch X yesterday, 1 failed run
    on Tuesday" — context that prevents re-uploading the same photos.
    """
    rows = (
        _connection()
        .execute(
            "SELECT * FROM ingest_sessions ORDER BY updated_at DESC LIMIT ?",
            (limit,),
        )
        .fetchall()
    )
    return [_row_to_session(row) for row in rows]


def get_session(thread_id: str) -> IngestSession | None:
    """Fetch a session by thread_id regardless of status."""
    row = (
        _connection()
        .execute("SELECT * FROM ingest_sessions WHERE thread_id = ?", (thread_id,))
        .fetchone()
    )
    return _row_to_session(row) if row else None


def mark_session_start(thread_id: str, photo_count: int) -> None:
    """Record a new run as ``running``. Called from the API before ``graph.invoke``."""
    now = dt.datetime.now().isoformat()
    _connection().execute(
        "INSERT INTO ingest_sessions (thread_id, status, created_at, updated_at, photo_count) "
        "VALUES (?, ?, ?, ?, ?)",
        (thread_id, STATUS_RUNNING, now, now, photo_count),
    )
    _connection().commit()


def mark_session_awaiting_review(thread_id: str) -> None:
    """Transition a session to ``awaiting_review`` after the graph interrupts."""
    _update_status(thread_id, STATUS_AWAITING_REVIEW)


def mark_session_done(thread_id: str) -> None:
    """Transition a session to ``done`` after the graph reaches END."""
    _update_status(thread_id, STATUS_DONE)


def mark_session_failed(thread_id: str, error: str) -> None:
    """Record an uncaught exception against this session."""
    _connection().execute(
        "UPDATE ingest_sessions SET status = ?, error = ?, updated_at = ? WHERE thread_id = ?",
        (STATUS_FAILED, error, dt.datetime.now().isoformat(), thread_id),
    )
    _connection().commit()


def _update_status(thread_id: str, status: str) -> None:
    _connection().execute(
        "UPDATE ingest_sessions SET status = ?, updated_at = ? WHERE thread_id = ?",
        (status, dt.datetime.now().isoformat(), thread_id),
    )
    _connection().commit()


# --- Session cluster results ---


def save_session_clusters(
    thread_id: str,
    clusters: list[dict],
    labels: dict[str, str],
    detections: list[dict],
    auto_assigned: list[str],
    matches: dict[str, list[dict]],
    store: object,
) -> None:
    """Persist cluster results + auto-assignments when a session completes.

    Called from the API layer right before ``mark_session_done``. The ``store``
    parameter is a ``GraphStore`` instance used to resolve person names.
    """
    # Build face_id → photo_id lookup from detections
    face_to_photo: dict[str, str] = {}
    for det in detections:
        face_to_photo[det["face_id"]] = det.get("photo_id", "")

    conn = _connection()

    # --- Persist reviewed clusters ---
    for cluster in clusters:
        cid = cluster["cluster_id"]
        label = labels.get(cid, "skip")
        person_id, person_name = _resolve_person(label, store)
        photo_ids = list({face_to_photo.get(fid, "") for fid in cluster["face_ids"]} - {""})

        # Get candidates for this cluster from matches (best per-face match aggregated)
        cluster_candidates = _aggregate_candidates(cluster["face_ids"], matches)

        conn.execute(
            "INSERT OR REPLACE INTO session_clusters "
            "(cluster_id, thread_id, thumbnails, face_count, date_range, "
            "candidates, label, person_id, person_name, photo_ids) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                cid,
                thread_id,
                json.dumps(cluster.get("representative_thumbnails", [])),
                len(cluster["face_ids"]),
                json.dumps(cluster.get("date_range")),
                json.dumps(cluster_candidates),
                label,
                person_id,
                person_name,
                json.dumps(photo_ids),
            ),
        )

    # --- Persist auto-assigned faces as pseudo-clusters ---
    # Group auto-assigned faces by the person they matched
    auto_by_person: dict[str, list[str]] = {}
    for face_id in auto_assigned:
        face_matches = matches.get(face_id, [])
        if face_matches:
            pid = face_matches[0]["person_id"]
            auto_by_person.setdefault(pid, []).append(face_id)

    for person_id, face_ids in auto_by_person.items():
        pseudo_id = f"auto_{thread_id}_{person_id}"
        person_name = _lookup_person_name(person_id, store)
        photo_ids = list({face_to_photo.get(fid, "") for fid in face_ids} - {""})

        # Get thumbnails from detections
        thumbs = [
            det.get("thumbnail_path", "")
            for det in detections
            if det["face_id"] in face_ids and det.get("thumbnail_path")
        ][:3]

        conn.execute(
            "INSERT OR REPLACE INTO session_clusters "
            "(cluster_id, thread_id, thumbnails, face_count, date_range, "
            "candidates, label, person_id, person_name, photo_ids) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                pseudo_id,
                thread_id,
                json.dumps(thumbs),
                len(face_ids),
                json.dumps(None),
                json.dumps([]),
                person_id,  # label = person_id (auto-assigned)
                person_id,
                person_name,
                json.dumps(photo_ids),
            ),
        )

    conn.commit()
    logger.info(
        "Saved %d cluster(s) + %d auto-assigned group(s) for session %s",
        len(clusters),
        len(auto_by_person),
        thread_id,
    )


def get_session_clusters(thread_id: str) -> list[dict]:
    """Read cluster results for a completed session."""
    rows = (
        _connection()
        .execute(
            "SELECT * FROM session_clusters WHERE thread_id = ? ORDER BY cluster_id",
            (thread_id,),
        )
        .fetchall()
    )
    return [
        {
            "cluster_id": row["cluster_id"],
            "thumbnails": json.loads(row["thumbnails"]),
            "face_count": row["face_count"],
            "date_range": json.loads(row["date_range"]) if row["date_range"] else None,
            "candidates": json.loads(row["candidates"]) if row["candidates"] else [],
            "label": row["label"],
            "person_id": row["person_id"],
            "person_name": row["person_name"],
            "photo_ids": json.loads(row["photo_ids"]) if row["photo_ids"] else [],
        }
        for row in rows
    ]


def _resolve_person(label: str, store: object) -> tuple[str | None, str | None]:
    """Resolve a cluster label to (person_id, person_name)."""
    if label == "skip":
        return None, None
    if label.startswith("new:"):
        name = label[4:].strip()
        # apply_labels already created this person — look up by name
        rows = store.query(  # type: ignore[attr-defined]
            "MATCH (p:Person) WHERE p.name = $name RETURN p.id AS id LIMIT 1",
            {"name": name},
        )
        pid = rows[0]["id"] if rows else None
        return pid, name
    # label is a person_id
    return label, _lookup_person_name(label, store)


def _lookup_person_name(person_id: str, store: object) -> str | None:
    """Look up a person's name from the KG."""
    rows = store.query(  # type: ignore[attr-defined]
        "MATCH (p:Person {id: $id}) RETURN p.name AS name",
        {"id": person_id},
    )
    return rows[0]["name"] if rows else None


def _aggregate_candidates(
    face_ids: list[str], matches: dict[str, list[dict]]
) -> list[dict]:
    """Aggregate best candidates across all faces in a cluster."""
    seen: dict[str, dict] = {}
    for fid in face_ids:
        for candidate in matches.get(fid, []):
            pid = candidate["person_id"]
            if pid not in seen or candidate["score"] > seen[pid]["score"]:
                seen[pid] = candidate
    return sorted(seen.values(), key=lambda c: c["score"], reverse=True)


# --- Startup reconciliation ---


def reconcile_on_startup() -> None:
    """Repair stale ``running`` rows left behind by a hard crash.

    Walks every row with ``status = 'running'`` and resolves it to either
    ``awaiting_review`` (the crash happened at the interrupt boundary before
    we could update the row) or ``failed`` (the crash happened mid-execution
    and the caregiver's run is unrecoverable).

    This is the only place the session registry touches LangGraph's internal
    tables, and it runs once per FastAPI lifespan — the cost doesn't matter.
    """
    saver = get_checkpointer()
    connection = _connection()
    stale_rows = connection.execute(
        "SELECT thread_id FROM ingest_sessions WHERE status = ?", (STATUS_RUNNING,)
    ).fetchall()

    recovered = 0
    failed = 0
    for row in stale_rows:
        thread_id = row["thread_id"]
        config = {"configurable": {"thread_id": thread_id}}
        tuple_ = saver.get_tuple(config)
        has_interrupt = tuple_ is not None and any(
            channel == "__interrupt__" for _task, channel, _value in (tuple_.pending_writes or [])
        )
        if has_interrupt:
            _update_status(thread_id, STATUS_AWAITING_REVIEW)
            recovered += 1
        else:
            mark_session_failed(thread_id, error="Process restart interrupted graph execution")
            failed += 1

    if recovered or failed:
        logger.info(
            "Ingest session reconcile: %d recovered to awaiting_review, %d marked failed",
            recovered,
            failed,
        )
