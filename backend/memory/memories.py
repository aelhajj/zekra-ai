"""Store and retrieve Memory nodes (nostalgic souvenirs tied to people)."""

import datetime as dt

from backend.graph.store import GraphStore
from backend.models.graph import Memory, MemoryCreate
from backend.utils import new_id


def create_memory(store: GraphStore, payload: MemoryCreate) -> Memory:
    """Persist a Memory node and attach it to each referenced Person."""
    memory = Memory(id=new_id("mem"), **payload.model_dump())
    store.create_node("Memory", memory, drop_fields=["people_ids"])
    for person_id in payload.people_ids:
        store.get_or_raise("Person", person_id)
        store.connect("HAS_MEMORY", "Person", person_id, "Memory", memory.id)
    return memory


def get_memory(store: GraphStore, memory_id: str) -> Memory:
    """Load a single Memory with its people_ids."""
    rows = store.query(
        "MATCH (m:Memory {id: $id}) "
        "OPTIONAL MATCH (p:Person)-[:HAS_MEMORY]->(m) "
        "RETURN m.id, m.title, m.description, m.date, m.created_at, m.updated_at, "
        "collect(DISTINCT p.id) AS people_ids",
        params={"id": memory_id},
    )
    if not rows:
        store.get_or_raise("Memory", memory_id)  # raises NodeNotFoundError
    return _hydrate(rows[0])


def list_memories(store: GraphStore, person_id: str | None = None) -> list[Memory]:
    """List memories, optionally filtered to a specific Person."""
    if person_id:
        cypher = (
            "MATCH (p:Person {id: $pid})-[:HAS_MEMORY]->(m:Memory) "
            "OPTIONAL MATCH (other:Person)-[:HAS_MEMORY]->(m) "
            "RETURN m.id, m.title, m.description, m.date, m.created_at, m.updated_at, "
            "collect(DISTINCT other.id) AS people_ids "
            "ORDER BY m.date DESC"
        )
        rows = store.query(cypher, params={"pid": person_id})
    else:
        cypher = (
            "MATCH (m:Memory) "
            "OPTIONAL MATCH (p:Person)-[:HAS_MEMORY]->(m) "
            "RETURN m.id, m.title, m.description, m.date, m.created_at, m.updated_at, "
            "collect(DISTINCT p.id) AS people_ids "
            "ORDER BY m.date DESC"
        )
        rows = store.query(cypher)
    return [_hydrate(row) for row in rows]


def delete_memory(store: GraphStore, memory_id: str) -> None:
    """Delete a Memory and detach its relationships."""
    store.get_or_raise("Memory", memory_id)
    store.execute("MATCH (m:Memory {id: $id}) DETACH DELETE m", {"id": memory_id})


def _hydrate(row: dict) -> Memory:
    date_raw = row.get("date")
    people_ids = row.get("people_ids") or []
    return Memory(
        id=str(row["id"]),
        title=str(row["title"]),
        description=str(row["description"]),
        date=dt.date.fromisoformat(str(date_raw)) if date_raw else None,
        created_at=dt.datetime.fromisoformat(str(row["created_at"])),
        updated_at=dt.datetime.fromisoformat(str(row["updated_at"])),
        people_ids=[pid for pid in people_ids if pid],
    )
