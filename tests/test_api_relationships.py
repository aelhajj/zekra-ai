"""REST CRUD tests for person-to-person RELATED_TO edges."""

from fastapi.testclient import TestClient

from backend.graph.store import GraphStore
from backend.models.graph import Person


def _seed_people(store: GraphStore) -> None:
    store.create_node("Person", Person(id="p_a", name="Ahmad", relationship="grandson"))
    store.create_node("Person", Person(id="p_s", name="Sara", relationship="daughter"))


class TestRelationshipsCrud:
    def test_upsert_list_delete(self, client: TestClient, store: GraphStore):
        _seed_people(store)

        resp = client.put(
            "/api/v1/people/p_a/related/p_s",
            json={"relation_type": "sister"},
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body == {"person_a_id": "p_a", "person_b_id": "p_s", "relation_type": "sister"}

        resp = client.get("/api/v1/people/p_a/related")
        assert resp.status_code == 200
        items = resp.json()
        assert len(items) == 1
        assert items[0]["relation_type"] == "sister"

        # Upsert overwrites relation_type
        resp = client.put(
            "/api/v1/people/p_a/related/p_s",
            json={"relation_type": "aunt"},
        )
        assert resp.status_code == 200

        resp = client.get("/api/v1/people/p_a/related")
        items = resp.json()
        assert len(items) == 1
        assert items[0]["relation_type"] == "aunt"

        resp = client.delete("/api/v1/people/p_a/related/p_s")
        assert resp.status_code == 204

        resp = client.get("/api/v1/people/p_a/related")
        assert resp.json() == []

    def test_upsert_unknown_person_404(self, client: TestClient, store: GraphStore):
        _seed_people(store)
        resp = client.put(
            "/api/v1/people/p_a/related/p_ghost",
            json={"relation_type": "sister"},
        )
        assert resp.status_code == 404
