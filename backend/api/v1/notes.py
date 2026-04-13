"""Note endpoints: reactive-lookup observations."""

from fastapi import APIRouter, Depends, Response

from backend.api.dependencies import get_store
from backend.graph.store import GraphStore
from backend.memory.store import create_note, delete_note, list_notes, list_notes_by_topic
from backend.models.graph import Note, NoteCreate

router = APIRouter(prefix="/notes", tags=["notes"])


@router.post("", status_code=201)
def create(
    body: NoteCreate,
    store: GraphStore = Depends(get_store),
) -> Note:
    """Persist a reactive-lookup observation. The agent `note` tool shares this path."""
    return create_note(store, body)


@router.get("")
def list_all(
    topic: str | None = None,
    limit: int = 50,
    store: GraphStore = Depends(get_store),
) -> list[Note]:
    """List notes, optionally filtered by topic substring."""
    if topic:
        return list_notes_by_topic(store, topic=topic, limit=limit)
    return list_notes(store, limit=limit)


@router.delete("/{note_id}", status_code=204, response_class=Response)
def delete(note_id: str, store: GraphStore = Depends(get_store)) -> None:
    delete_note(store, note_id)
