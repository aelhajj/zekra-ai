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

_SCHEMA = """
CREATE TABLE IF NOT EXISTS ingest_sessions (
    thread_id    TEXT PRIMARY KEY,
    status       TEXT NOT NULL,
    created_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    photo_count  INTEGER NOT NULL,
    error        TEXT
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
    connection.execute(_SCHEMA)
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
            mark_session_failed(
                thread_id, error="Process restart interrupted graph execution"
            )
            failed += 1

    if recovered or failed:
        logger.info(
            "Ingest session reconcile: %d recovered to awaiting_review, %d marked failed",
            recovered,
            failed,
        )
