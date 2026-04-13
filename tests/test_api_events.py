"""REST CRUD tests for Event."""

import datetime as dt

from fastapi.testclient import TestClient

from backend.graph.store import GraphStore
from backend.models.graph import Person


def _seed_person(store: GraphStore, person_id: str = "p_sarah") -> None:
    store.create_node(
        "Person", Person(id=person_id, name="Dr. Sarah", relationship="doctor")
    )


class TestEventsCrud:
    def test_create_list_delete_roundtrip(self, client: TestClient, store: GraphStore):
        _seed_person(store)
        future = (dt.datetime.now() + dt.timedelta(days=3)).replace(microsecond=0)

        resp = client.post(
            "/api/v1/events",
            json={
                "title": "Doctor checkup",
                "event_date": future.isoformat(),
                "event_type": "appointment",
                "person_id": "p_sarah",
            },
        )
        assert resp.status_code == 201
        created = resp.json()
        assert created["id"].startswith("evt_")
        event_id = created["id"]

        resp = client.get("/api/v1/events/upcoming")
        assert resp.status_code == 200
        items = resp.json()
        assert len(items) == 1
        assert items[0]["person_id"] == "p_sarah"

        resp = client.delete(f"/api/v1/events/{event_id}")
        assert resp.status_code == 204

        resp = client.delete(f"/api/v1/events/{event_id}")
        assert resp.status_code == 404

    def test_past_event_not_in_upcoming(self, client: TestClient):
        past = (dt.datetime.now() - dt.timedelta(days=3)).replace(microsecond=0)
        client.post(
            "/api/v1/events",
            json={
                "title": "Old appointment",
                "event_date": past.isoformat(),
                "event_type": "appointment",
            },
        )
        resp = client.get("/api/v1/events/upcoming")
        assert resp.status_code == 200
        assert resp.json() == []
