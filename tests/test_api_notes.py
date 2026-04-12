"""REST CRUD tests for Note."""

from fastapi.testclient import TestClient


class TestNotesCrud:
    def test_create_list_delete_roundtrip(self, client: TestClient):
        resp = client.post(
            "/api/v1/notes",
            json={
                "topic": "keys_location",
                "content": "on the kitchen counter",
                "category": "volatile",
            },
        )
        assert resp.status_code == 201
        created = resp.json()
        assert created["id"].startswith("note_")
        note_id = created["id"]

        resp = client.get("/api/v1/notes")
        assert resp.status_code == 200
        assert any(n["id"] == note_id for n in resp.json())

        resp = client.get("/api/v1/notes?topic=keys")
        assert resp.status_code == 200
        assert len(resp.json()) == 1

        resp = client.delete(f"/api/v1/notes/{note_id}")
        assert resp.status_code == 204

        resp = client.delete(f"/api/v1/notes/{note_id}")
        assert resp.status_code == 404

    def test_topic_filter_no_match(self, client: TestClient):
        client.post(
            "/api/v1/notes",
            json={"topic": "keys_location", "content": "on the counter"},
        )
        resp = client.get("/api/v1/notes?topic=wallet")
        assert resp.status_code == 200
        assert resp.json() == []
