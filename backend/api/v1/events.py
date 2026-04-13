"""Event endpoints: scheduled things the patient attends."""

import datetime as dt

from fastapi import APIRouter, Depends, Response

from backend.api.dependencies import get_store
from backend.graph.store import GraphStore
from backend.memory.events import create_event, delete_event, list_upcoming_events
from backend.models.graph import Event, EventCreate

router = APIRouter(prefix="/events", tags=["events"])


@router.post("", status_code=201)
def create(
    body: EventCreate,
    store: GraphStore = Depends(get_store),
) -> Event:
    """Caregiver creates a scheduled event."""
    return create_event(store, body)


@router.get("/upcoming")
def list_upcoming(
    after: dt.datetime | None = None,
    limit: int = 50,
    store: GraphStore = Depends(get_store),
) -> list[Event]:
    return list_upcoming_events(store, after=after, limit=limit)


@router.delete("/{event_id}", status_code=204, response_class=Response)
def delete(event_id: str, store: GraphStore = Depends(get_store)) -> None:
    delete_event(store, event_id)
