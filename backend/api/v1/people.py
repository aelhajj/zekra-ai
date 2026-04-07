"""People endpoints: list, annotate, manual create."""

from fastapi import APIRouter, Depends, HTTPException

from backend.api.dependencies import get_store
from backend.api.models import PersonCreate, PersonUpdate
from backend.graph.store import GraphStore
from backend.models.graph import Person
from backend.utils import new_id

router = APIRouter(prefix="/people", tags=["people"])


@router.get("")
def list_people(store: GraphStore = Depends(get_store)) -> list[dict]:
    return store.query(
        "MATCH (p:Person) RETURN p.id, p.name, p.relationship, p.description ORDER BY p.name"
    )


@router.get("/{person_id}")
def get_person(person_id: str, store: GraphStore = Depends(get_store)) -> Person:
    store.get_or_raise("Person", person_id)
    rows = store.query(
        "MATCH (n:Person {id: $id}) RETURN n.id, n.name, n.relationship, n.description, n.date_of_birth, n.notes",
        params={"id": person_id},
    )
    return Person(**rows[0])


@router.post("", status_code=201)
def create_person(
    body: PersonCreate,
    store: GraphStore = Depends(get_store),
) -> Person:
    """Create a person manually (fallback until face clustering auto-creates people)."""
    person = Person(id=new_id("p"), **body.model_dump())
    store.create_node("Person", person)
    return person


@router.patch("/{person_id}")
def update_person(
    person_id: str,
    body: PersonUpdate,
    store: GraphStore = Depends(get_store),
) -> Person:
    """Annotate a person with name, relationship, and memories."""
    store.get_or_raise("Person", person_id)
    updates = body.model_dump(exclude_none=True)
    if not updates:
        raise HTTPException(400, "No fields to update")
    set_clauses = ", ".join(f"p.{k} = ${k}" for k in updates)
    store.execute(f"MATCH (p:Person {{id: $id}}) SET {set_clauses}", {"id": person_id, **updates})
    rows = store.query(
        "MATCH (n:Person {id: $id}) RETURN n.id, n.name, n.relationship, n.description, n.date_of_birth, n.notes",
        params={"id": person_id},
    )
    return Person(**rows[0])
