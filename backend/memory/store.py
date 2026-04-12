"""Store and retrieve Note nodes (reactive-lookup observations) via GraphStore."""

import datetime as dt

from backend.graph.store import GraphStore
from backend.logging import logger
from backend.models.graph import DecayCategory, Note, NoteCreate
from backend.utils import new_id


def create_note(store: GraphStore, payload: NoteCreate) -> Note:
    """Persist a NoteCreate payload as a Note node and return it."""
    note = Note(id=new_id("note"), **payload.model_dump())
    store.create_node("Note", note)
    logger.info("Stored note: topic=%s, content=%s", note.topic, note.content)
    return note


def list_notes_by_topic(store: GraphStore, topic: str, limit: int = 50) -> list[Note]:
    """Return notes whose topic contains the query, newest first."""
    rows = store.query(
        "MATCH (n:Note) WHERE n.topic CONTAINS $topic "
        "RETURN n.id, n.topic, n.content, n.category, n.observed_at, n.event_expires "
        "ORDER BY n.observed_at DESC LIMIT $limit",
        params={"topic": topic, "limit": limit},
    )
    return [_hydrate(row) for row in rows]


def list_notes(store: GraphStore, limit: int = 50) -> list[Note]:
    """Return all notes, newest first."""
    rows = store.query(
        "MATCH (n:Note) "
        "RETURN n.id, n.topic, n.content, n.category, n.observed_at, n.event_expires "
        "ORDER BY n.observed_at DESC LIMIT $limit",
        params={"limit": limit},
    )
    return [_hydrate(row) for row in rows]


def delete_note(store: GraphStore, note_id: str) -> None:
    """Delete a Note by id; raises NodeNotFoundError if absent."""
    store.get_or_raise("Note", note_id)
    store.execute("MATCH (n:Note {id: $id}) DETACH DELETE n", {"id": note_id})


def _hydrate(row: dict) -> Note:
    """Build a Note from a Cypher row, decoding ISO timestamps."""
    event_expires_raw = row.get("event_expires")
    return Note(
        id=str(row["id"]),
        topic=str(row["topic"]),
        content=str(row["content"]),
        category=DecayCategory(str(row["category"])),
        observed_at=dt.datetime.fromisoformat(str(row["observed_at"])),
        event_expires=(
            dt.datetime.fromisoformat(str(event_expires_raw)) if event_expires_raw else None
        ),
    )
