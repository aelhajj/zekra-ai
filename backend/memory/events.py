"""Store and retrieve Event nodes (dated things to attend)."""

import datetime as dt

from backend.graph.store import GraphStore
from backend.models.graph import Event, EventCreate
from backend.utils import new_id


def create_event(store: GraphStore, payload: EventCreate) -> Event:
    """Persist an Event and attach to a Person via HAS_EVENT if person_id is set."""
    event = Event(id=new_id("evt"), **payload.model_dump())
    store.create_node("Event", event, drop_fields=["person_id"])
    if payload.person_id:
        store.get_or_raise("Person", payload.person_id)
        store.connect("HAS_EVENT", "Person", payload.person_id, "Event", event.id)
    return event


def get_event(store: GraphStore, event_id: str) -> Event:
    rows = store.query(
        "MATCH (e:Event {id: $id}) "
        "OPTIONAL MATCH (p:Person)-[:HAS_EVENT]->(e) "
        "RETURN e.id, e.title, e.description, e.event_date, e.event_type, "
        "e.created_at, e.updated_at, p.id AS person_id",
        params={"id": event_id},
    )
    if not rows:
        store.get_or_raise("Event", event_id)
    return _hydrate(rows[0])


def list_upcoming_events(
    store: GraphStore,
    after: dt.datetime | None = None,
    limit: int = 50,
) -> list[Event]:
    """Return events with `event_date >= after`, earliest first."""
    cutoff = (after or dt.datetime.now()).isoformat()
    rows = store.query(
        "MATCH (e:Event) WHERE e.event_date >= $after "
        "OPTIONAL MATCH (p:Person)-[:HAS_EVENT]->(e) "
        "RETURN e.id, e.title, e.description, e.event_date, e.event_type, "
        "e.created_at, e.updated_at, p.id AS person_id "
        "ORDER BY e.event_date ASC LIMIT $limit",
        params={"after": cutoff, "limit": limit},
    )
    return [_hydrate(row) for row in rows]


def delete_event(store: GraphStore, event_id: str) -> None:
    store.get_or_raise("Event", event_id)
    store.execute("MATCH (e:Event {id: $id}) DETACH DELETE e", {"id": event_id})


def _hydrate(row: dict) -> Event:
    description = row.get("description")
    person_id = row.get("person_id")
    return Event(
        id=str(row["id"]),
        title=str(row["title"]),
        description=str(description) if description else None,
        event_date=dt.datetime.fromisoformat(str(row["event_date"])),
        event_type=str(row["event_type"]),
        person_id=str(person_id) if person_id else None,
        created_at=dt.datetime.fromisoformat(str(row["created_at"])),
        updated_at=dt.datetime.fromisoformat(str(row["updated_at"])),
    )
