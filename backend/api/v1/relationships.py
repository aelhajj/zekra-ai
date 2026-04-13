"""Relationship endpoints: RELATED_TO edges between People."""

from fastapi import APIRouter, Depends, Response

from backend.api.dependencies import get_store
from backend.api.models import RelationshipRead, RelationshipUpsert
from backend.graph.store import GraphStore
from backend.memory.relationships import (
    list_relationships_for_person,
    remove_relationship,
    set_relationship,
)

router = APIRouter(prefix="/people", tags=["relationships"])


@router.put("/{a_id}/related/{b_id}")
def upsert(
    a_id: str,
    b_id: str,
    body: RelationshipUpsert,
    store: GraphStore = Depends(get_store),
) -> RelationshipRead:
    return set_relationship(store, a_id, b_id, body.relation_type)


@router.get("/{person_id}/related")
def list_related(
    person_id: str,
    store: GraphStore = Depends(get_store),
) -> list[RelationshipRead]:
    return list_relationships_for_person(store, person_id)


@router.delete("/{a_id}/related/{b_id}", status_code=204, response_class=Response)
def delete(
    a_id: str,
    b_id: str,
    store: GraphStore = Depends(get_store),
) -> None:
    remove_relationship(store, a_id, b_id)
