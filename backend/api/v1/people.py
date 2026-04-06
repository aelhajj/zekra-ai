"""People endpoints: list, annotate, manual create."""

import pandas as pd
from fastapi import APIRouter, Depends, HTTPException
from kglite import KnowledgeGraph

from backend.api.dependencies import get_kg, get_settings
from backend.api.errors import get_or_404
from backend.api.models import PersonCreate, PersonUpdate
from backend.config import Settings
from backend.graph.queries import cypher_dicts, save_pack
from backend.models.graph import Person
from backend.utils import new_id

router = APIRouter(prefix="/people", tags=["people"])


@router.get("")
def list_people(kg: KnowledgeGraph = Depends(get_kg)) -> list[dict]:
    return cypher_dicts(
        kg, "MATCH (p:Person) RETURN p.id, p.name, p.relationship, p.description ORDER BY p.name"
    )


@router.get("/{person_id}")
def get_person(person_id: str, kg: KnowledgeGraph = Depends(get_kg)) -> Person:
    get_or_404(kg, "Person", person_id)
    rows = cypher_dicts(
        kg,
        "MATCH (n:Person {id: $id}) RETURN n.id, n.name, n.relationship, n.description, n.date_of_birth, n.notes",
        params={"id": person_id},
    )
    return Person(**rows[0])


@router.post("", status_code=201)
def create_person(
    body: PersonCreate,
    kg: KnowledgeGraph = Depends(get_kg),
    settings: Settings = Depends(get_settings),
) -> Person:
    """Create a person manually (fallback until face clustering auto-creates people)."""
    person = Person(id=new_id("p"), **body.model_dump())
    df = pd.DataFrame([person.model_dump()])
    kg.add_nodes(df, "Person", "id", node_title_field="name", conflict_handling="skip")
    save_pack(kg, settings)
    return person


@router.patch("/{person_id}")
def update_person(
    person_id: str,
    body: PersonUpdate,
    kg: KnowledgeGraph = Depends(get_kg),
    settings: Settings = Depends(get_settings),
) -> Person:
    """Annotate a person with name, relationship, and memories."""
    get_or_404(kg, "Person", person_id)
    updates = body.model_dump(exclude_none=True)
    if not updates:
        raise HTTPException(400, "No fields to update")
    set_clauses = ", ".join(f"p.{k} = ${k}" for k in updates)
    kg.cypher(
        f"MATCH (p:Person {{id: $id}}) SET {set_clauses}", params={"id": person_id, **updates}
    )
    save_pack(kg, settings)
    rows = cypher_dicts(
        kg,
        "MATCH (n:Person {id: $id}) RETURN n.id, n.name, n.relationship, n.description, n.date_of_birth, n.notes",
        params={"id": person_id},
    )
    return Person(**rows[0])
