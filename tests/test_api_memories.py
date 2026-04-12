"""REST CRUD tests for Memory."""

from fastapi.testclient import TestClient

from backend.graph.store import GraphStore
from backend.models.graph import Person


def _seed_person(store: GraphStore, person_id: str = "p_ahmad") -> None:
    store.create_node(
        "Person", Person(id=person_id, name="Ahmad", relationship="grandson")
    )


class TestMemoriesCrud:
    def test_create_list_delete_roundtrip(self, client: TestClient, store: GraphStore):
        _seed_person(store)

        resp = client.post(
            "/api/v1/memories",
            json={
                "title": "Park visits",
                "description": "Every Friday at the park",
                "date": "1985-06-01",
                "people_ids": ["p_ahmad"],
            },
        )
        assert resp.status_code == 201
        created = resp.json()
        assert created["id"].startswith("mem_")
        assert created["title"] == "Park visits"
        assert created["people_ids"] == ["p_ahmad"]
        memory_id = created["id"]

        resp = client.get("/api/v1/memories")
        assert resp.status_code == 200
        assert any(m["id"] == memory_id for m in resp.json())

        resp = client.get(f"/api/v1/memories?person_id=p_ahmad")
        assert resp.status_code == 200
        items = resp.json()
        assert len(items) == 1
        assert items[0]["people_ids"] == ["p_ahmad"]

        resp = client.delete(f"/api/v1/memories/{memory_id}")
        assert resp.status_code == 204

        resp = client.delete(f"/api/v1/memories/{memory_id}")
        assert resp.status_code == 404

    def test_create_without_people_ok(self, client: TestClient):
        resp = client.post(
            "/api/v1/memories",
            json={"title": "Solo walk", "description": "Morning routine"},
        )
        assert resp.status_code == 201
        assert resp.json()["people_ids"] == []
