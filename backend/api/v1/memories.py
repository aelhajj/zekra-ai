"""Memory endpoints: nostalgic souvenirs tied to people."""

from fastapi import APIRouter, Depends, Response

from backend.api.dependencies import get_store
from backend.graph.store import GraphStore
from backend.memory.memories import create_memory, delete_memory, list_memories
from backend.models.graph import Memory, MemoryCreate

router = APIRouter(prefix="/memories", tags=["memories"])


@router.post("", status_code=201)
def create(
    body: MemoryCreate,
    store: GraphStore = Depends(get_store),
) -> Memory:
    """Caregiver creates a shared-experience memory."""
    return create_memory(store, body)


@router.get("")
def list_all(
    person_id: str | None = None,
    store: GraphStore = Depends(get_store),
) -> list[Memory]:
    """List memories, optionally filtered by person_id."""
    return list_memories(store, person_id=person_id)


@router.delete("/{memory_id}", status_code=204, response_class=Response)
def delete(memory_id: str, store: GraphStore = Depends(get_store)) -> None:
    delete_memory(store, memory_id)
