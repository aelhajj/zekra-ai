"""Tests for graph schema, store, and loader."""

from backend.graph.store import GraphStore
from backend.models.graph import Memory, Person, Photo


class TestLoader:
    def test_create_node(self, store: GraphStore):
        person = Person(id="p1", name="Ahmad", relationship="grandson")
        store.create_node("Person", person)
        rows = store.query("MATCH (p:Person) RETURN p.id, p.name")
        assert len(rows) == 1
        assert rows[0]["name"] == "Ahmad"

    def test_add_nodes_empty(self, store: GraphStore):
        count = store.add_nodes("Person", [])
        assert count == 0

    def test_add_nodes_no_duplicates(self, store: GraphStore):
        people = [Person(id="p1", name="Ahmad", relationship="grandson")]
        store.add_nodes("Person", people)
        store.add_nodes("Person", people)
        rows = store.query("MATCH (p:Person) RETURN p.id")
        assert len(rows) == 1

    def test_create_node_drop_fields(self, store: GraphStore):
        photo = Photo(id="ph1", person_id="p1", file_path="photos/p1/1.jpg", label="Young Ahmad")
        store.create_node("Photo", photo, drop_fields=["person_id"])
        rows = store.query("MATCH (ph:Photo {id: 'ph1'}) RETURN ph.label")
        assert len(rows) == 1

    def test_connect(self, store: GraphStore):
        store.create_node("Person", Person(id="p1", name="Ahmad", relationship="grandson"))
        store.create_node("Photo", Photo(id="ph1", person_id="p1", file_path="photos/p1/1.jpg", label="Young Ahmad"), drop_fields=["person_id"])
        store.connect("HAS_PHOTO", "Person", "p1", "Photo", "ph1")
        rows = store.query("MATCH (p:Person)-[:HAS_PHOTO]->(ph:Photo) RETURN ph.id")
        assert len(rows) == 1

    def test_add_connections_empty(self, store: GraphStore):
        count = store.add_connections("HAS_PHOTO", "Person", "Photo", [])
        assert count == 0


def _populate(store: GraphStore) -> None:
    """Populate a store with test data."""
    store.add_nodes("Person", [
        Person(id="ahmad", name="Ahmad", relationship="grandson", description="Tall, brown eyes"),
        Person(id="dr_sarah", name="Dr. Sarah", relationship="doctor"),
    ])
    store.add_nodes("Photo", [
        Photo(id="ph1", person_id="ahmad", file_path="photos/ahmad/child.jpg", label="Ahmad age 5", age_era="child"),
        Photo(id="ph2", person_id="ahmad", file_path="photos/ahmad/adult.jpg", label="Ahmad age 30", age_era="adult"),
    ], drop_fields=["person_id"])
    store.add_connections("HAS_PHOTO", "Person", "Photo", [("ahmad", "ph1"), ("ahmad", "ph2")])
    store.add_nodes("Memory", [
        Memory(id="m1", title="Park visits", description="Every Friday at the park", people_ids=["ahmad"]),
    ], drop_fields=["people_ids"])
    store.connect("HAS_MEMORY", "Person", "ahmad", "Memory", "m1")


class TestGraphQueries:
    def test_find_person_by_name(self, store: GraphStore):
        _populate(store)
        rows = store.query("MATCH (p:Person) WHERE p.name CONTAINS 'Ahmad' RETURN p.name")
        assert len(rows) == 1

    def test_person_photos(self, store: GraphStore):
        _populate(store)
        rows = store.query("MATCH (p:Person {id: 'ahmad'})-[:HAS_PHOTO]->(ph:Photo) RETURN ph.label")
        assert len(rows) == 2

    def test_person_memories(self, store: GraphStore):
        _populate(store)
        rows = store.query("MATCH (p:Person {id: 'ahmad'})-[:HAS_MEMORY]->(m:Memory) RETURN m.title")
        assert len(rows) == 1

    def test_list_people(self, store: GraphStore):
        _populate(store)
        rows = store.query("MATCH (p:Person) RETURN p.name, p.relationship ORDER BY p.name")
        assert len(rows) == 2
