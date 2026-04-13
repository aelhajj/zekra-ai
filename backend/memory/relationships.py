"""Manage RELATED_TO edges between People with a `relation_type` property."""

from backend.api.models import RelationshipRead
from backend.graph.store import GraphStore


def set_relationship(
    store: GraphStore,
    person_a_id: str,
    person_b_id: str,
    relation_type: str,
) -> RelationshipRead:
    """Upsert a RELATED_TO edge from A to B with the given relation_type."""
    store.get_or_raise("Person", person_a_id)
    store.get_or_raise("Person", person_b_id)

    store.execute(
        "MATCH (a:Person {id: $a})-[r:RELATED_TO]->(b:Person {id: $b}) DELETE r",
        {"a": person_a_id, "b": person_b_id},
    )
    store.execute(
        "MATCH (a:Person {id: $a}), (b:Person {id: $b}) "
        "CREATE (a)-[:RELATED_TO {relation_type: $rt}]->(b)",
        {"a": person_a_id, "b": person_b_id, "rt": relation_type},
    )
    return RelationshipRead(
        person_a_id=person_a_id, person_b_id=person_b_id, relation_type=relation_type
    )


def list_relationships_for_person(
    store: GraphStore, person_id: str
) -> list[RelationshipRead]:
    """Return outgoing RELATED_TO edges from the given Person."""
    store.get_or_raise("Person", person_id)
    rows = store.query(
        "MATCH (a:Person {id: $id})-[r:RELATED_TO]->(b:Person) "
        "RETURN a.id AS person_a_id, b.id AS person_b_id, r.relation_type AS relation_type",
        params={"id": person_id},
    )
    return [
        RelationshipRead(
            person_a_id=str(row["person_a_id"]),
            person_b_id=str(row["person_b_id"]),
            relation_type=str(row.get("relation_type") or ""),
        )
        for row in rows
    ]


def remove_relationship(store: GraphStore, person_a_id: str, person_b_id: str) -> None:
    """Delete the RELATED_TO edge from A to B if it exists."""
    store.get_or_raise("Person", person_a_id)
    store.get_or_raise("Person", person_b_id)
    store.execute(
        "MATCH (a:Person {id: $a})-[r:RELATED_TO]->(b:Person {id: $b}) DELETE r",
        {"a": person_a_id, "b": person_b_id},
    )
