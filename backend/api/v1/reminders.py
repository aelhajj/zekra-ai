"""Reminder endpoints: unified proactive surfacing layer."""

import datetime as dt

from fastapi import APIRouter, Depends, Response

from backend.api.dependencies import get_store
from backend.api.models import ReminderCreateRequest
from backend.graph.store import GraphStore
from backend.memory.reminders import (
    create_reminder,
    delete_reminder,
    list_due_reminders,
    mark_done,
)
from backend.models.graph import ReminderCreate, ReminderRead

router = APIRouter(prefix="/reminders", tags=["reminders"])


@router.post("", status_code=201)
def create(
    body: ReminderCreateRequest,
    store: GraphStore = Depends(get_store),
) -> ReminderRead:
    """Caregiver or patient creates a Reminder.

    If `event_id` or `med_schedule_id` is set, a FOR_EVENT / FOR_MEDICATION
    edge is added so the reminder surfaces with its linked domain entity.
    """
    payload = ReminderCreate(**body.model_dump(exclude={"event_id", "med_schedule_id"}))
    reminder = create_reminder(
        store,
        payload,
        event_id=body.event_id,
        med_schedule_id=body.med_schedule_id,
    )
    return ReminderRead(
        **reminder.model_dump(),
        event_id=body.event_id,
        med_schedule_id=body.med_schedule_id,
    )


@router.get("/due")
def list_due(
    before: dt.datetime | None = None,
    limit: int = 50,
    category: str | None = None,
    store: GraphStore = Depends(get_store),
) -> list[ReminderRead]:
    """Reminders with `trigger_at <= before` and not yet done."""
    cutoff = before or dt.datetime.now() + dt.timedelta(hours=24)
    return list_due_reminders(store, before=cutoff, limit=limit, category=category)


@router.post("/{reminder_id}/done")
def complete(reminder_id: str, store: GraphStore = Depends(get_store)) -> ReminderRead:
    return mark_done(store, reminder_id)


@router.delete("/{reminder_id}", status_code=204, response_class=Response)
def delete(reminder_id: str, store: GraphStore = Depends(get_store)) -> None:
    delete_reminder(store, reminder_id)
