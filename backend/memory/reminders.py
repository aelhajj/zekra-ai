"""Store and retrieve Reminder nodes (proactive surfacing layer).

A Reminder can stand alone (freeform todo) or link to an Event / MedSchedule
via `FOR_EVENT` / `FOR_MEDICATION` edges. `list_due_reminders` resolves those
edges in a single query so callers (REST, agent tools) get a unified view.
"""

import datetime as dt

from backend.graph.store import GraphStore
from backend.models.graph import Reminder, ReminderCreate, ReminderRead
from backend.utils import new_id


def create_reminder(
    store: GraphStore,
    payload: ReminderCreate,
    event_id: str | None = None,
    med_schedule_id: str | None = None,
) -> Reminder:
    """Persist a Reminder; optionally link to an Event or MedSchedule via edges."""
    reminder = Reminder(id=new_id("rem"), **payload.model_dump())
    store.create_node("Reminder", reminder)

    if payload.person_id:
        store.get_or_raise("Person", payload.person_id)
        store.connect("REMINDER_FOR", "Reminder", reminder.id, "Person", payload.person_id)
    if event_id:
        store.get_or_raise("Event", event_id)
        store.connect("FOR_EVENT", "Reminder", reminder.id, "Event", event_id)
    if med_schedule_id:
        store.get_or_raise("MedSchedule", med_schedule_id)
        store.connect("FOR_MEDICATION", "Reminder", reminder.id, "MedSchedule", med_schedule_id)

    return reminder


def get_reminder(store: GraphStore, reminder_id: str) -> ReminderRead:
    """Load a Reminder with its resolved edges."""
    rows = store.query(
        "MATCH (r:Reminder {id: $id}) "
        "OPTIONAL MATCH (r)-[:FOR_EVENT]->(e:Event) "
        "OPTIONAL MATCH (r)-[:FOR_MEDICATION]->(ms:MedSchedule) "
        "RETURN r.id, r.title, r.content, r.trigger_at, r.recurrence, r.done, "
        "r.category, r.person_id, r.created_at, r.updated_at, "
        "e.id AS event_id, ms.id AS med_schedule_id",
        params={"id": reminder_id},
    )
    if not rows:
        store.get_or_raise("Reminder", reminder_id)
    return _hydrate(rows[0])


def list_due_reminders(
    store: GraphStore,
    before: dt.datetime,
    limit: int = 50,
    category: str | None = None,
) -> list[ReminderRead]:
    """Return pending reminders whose trigger_at is on or before `before`.

    Reminders with no `trigger_at` are excluded — they represent intent
    without a surface time (e.g. a draft), so they shouldn't auto-surface.
    """
    clauses = ["r.trigger_at <> ''", "r.trigger_at <= $before", "r.done = false"]
    params: dict = {"before": before.isoformat(), "limit": limit}
    if category:
        clauses.append("r.category = $category")
        params["category"] = category

    cypher = (
        "MATCH (r:Reminder) WHERE " + " AND ".join(clauses) + " "
        "OPTIONAL MATCH (r)-[:FOR_EVENT]->(e:Event) "
        "OPTIONAL MATCH (r)-[:FOR_MEDICATION]->(ms:MedSchedule) "
        "RETURN r.id, r.title, r.content, r.trigger_at, r.recurrence, r.done, "
        "r.category, r.person_id, r.created_at, r.updated_at, "
        "e.id AS event_id, ms.id AS med_schedule_id "
        "ORDER BY r.trigger_at ASC LIMIT $limit"
    )
    rows = store.query(cypher, params=params)
    return [_hydrate(row) for row in rows]


def mark_done(store: GraphStore, reminder_id: str) -> ReminderRead:
    """Mark a reminder as done. Returns the updated record."""
    store.get_or_raise("Reminder", reminder_id)
    store.execute(
        "MATCH (r:Reminder {id: $id}) SET r.done = true, r.updated_at = $now",
        {"id": reminder_id, "now": dt.datetime.now().isoformat()},
    )
    return get_reminder(store, reminder_id)


def delete_reminder(store: GraphStore, reminder_id: str) -> None:
    """Delete a Reminder and detach its edges."""
    store.get_or_raise("Reminder", reminder_id)
    store.execute("MATCH (r:Reminder {id: $id}) DETACH DELETE r", {"id": reminder_id})


def _hydrate(row: dict) -> ReminderRead:
    trigger_raw = row.get("trigger_at")
    recurrence_raw = row.get("recurrence")
    person_id_raw = row.get("person_id")
    event_id = row.get("event_id")
    med_schedule_id = row.get("med_schedule_id")
    return ReminderRead(
        id=str(row["id"]),
        title=str(row["title"]),
        content=str(row.get("content") or ""),
        trigger_at=dt.datetime.fromisoformat(str(trigger_raw)) if trigger_raw else None,
        recurrence=str(recurrence_raw) if recurrence_raw else None,
        done=bool(row["done"]),
        category=str(row["category"]),
        person_id=str(person_id_raw) if person_id_raw else None,
        event_id=str(event_id) if event_id else None,
        med_schedule_id=str(med_schedule_id) if med_schedule_id else None,
        created_at=dt.datetime.fromisoformat(str(row["created_at"])),
        updated_at=dt.datetime.fromisoformat(str(row["updated_at"])),
    )
