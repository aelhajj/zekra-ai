"""REST CRUD tests for Reminder, including linked Event and MedSchedule edges."""

import datetime as dt

from fastapi.testclient import TestClient

from backend.graph.store import GraphStore
from backend.models.graph import Event, MedSchedule


def _seed_event(store: GraphStore, event_id: str = "evt_test") -> None:
    store.create_node(
        "Event",
        Event(
            id=event_id,
            title="Checkup",
            event_date=dt.datetime.now() + dt.timedelta(days=2),
            event_type="appointment",
        ),
        drop_fields=["person_id"],
    )


def _seed_med_schedule(store: GraphStore, med_id: str = "ms_test") -> None:
    store.create_node(
        "MedSchedule",
        MedSchedule(id=med_id, medication="Donepezil", dosage="10mg", times=["08:00"]),
    )


class TestRemindersCrud:
    def test_create_due_done_delete(self, client: TestClient):
        trigger = (dt.datetime.now() + dt.timedelta(hours=1)).replace(microsecond=0)
        resp = client.post(
            "/api/v1/reminders",
            json={"title": "Pay rent", "trigger_at": trigger.isoformat()},
        )
        assert resp.status_code == 201
        reminder = resp.json()
        assert reminder["id"].startswith("rem_")
        assert reminder["done"] is False
        reminder_id = reminder["id"]

        resp = client.get("/api/v1/reminders/due")
        assert resp.status_code == 200
        items = resp.json()
        assert any(r["id"] == reminder_id for r in items)

        resp = client.post(f"/api/v1/reminders/{reminder_id}/done")
        assert resp.status_code == 200
        assert resp.json()["done"] is True

        resp = client.get("/api/v1/reminders/due")
        assert all(r["id"] != reminder_id for r in resp.json())

        resp = client.delete(f"/api/v1/reminders/{reminder_id}")
        assert resp.status_code == 204

        resp = client.delete(f"/api/v1/reminders/{reminder_id}")
        assert resp.status_code == 404

    def test_reminder_linked_to_event(self, client: TestClient, store: GraphStore):
        _seed_event(store, "evt_test")
        trigger = (dt.datetime.now() + dt.timedelta(hours=2)).replace(microsecond=0)

        resp = client.post(
            "/api/v1/reminders",
            json={
                "title": "Leave for appt",
                "trigger_at": trigger.isoformat(),
                "event_id": "evt_test",
            },
        )
        assert resp.status_code == 201
        assert resp.json()["event_id"] == "evt_test"

        resp = client.get("/api/v1/reminders/due")
        assert resp.status_code == 200
        items = resp.json()
        assert items[0]["event_id"] == "evt_test"
        assert items[0]["med_schedule_id"] is None

    def test_reminder_linked_to_medication(self, client: TestClient, store: GraphStore):
        _seed_med_schedule(store, "ms_test")
        trigger = (dt.datetime.now() + dt.timedelta(hours=1)).replace(microsecond=0)

        resp = client.post(
            "/api/v1/reminders",
            json={
                "title": "Take Donepezil",
                "trigger_at": trigger.isoformat(),
                "med_schedule_id": "ms_test",
            },
        )
        assert resp.status_code == 201

        resp = client.get("/api/v1/reminders/due")
        items = resp.json()
        assert items[0]["med_schedule_id"] == "ms_test"
        assert items[0]["event_id"] is None

    def test_reminder_without_trigger_not_due(self, client: TestClient):
        resp = client.post("/api/v1/reminders", json={"title": "Draft todo"})
        assert resp.status_code == 201

        resp = client.get("/api/v1/reminders/due")
        assert resp.json() == []
