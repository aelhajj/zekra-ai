"""Tests for graph schema, store, and loader."""

from backend.graph.store import GraphStore
from backend.models.graph import FaceDetection, Memory, Person, Photo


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

    def test_create_photo(self, store: GraphStore):
        photo = Photo(id="ph1", file_path="photos/1.jpg", label="Young Ahmad")
        store.create_node("Photo", photo)
        rows = store.query("MATCH (ph:Photo {id: 'ph1'}) RETURN ph.label")
        assert len(rows) == 1

    def test_create_face_detection_with_extras(self, store: GraphStore):
        store.create_node("Photo", Photo(id="ph1", file_path="photos/1.jpg", label="test"))
        fd = FaceDetection(
            id="fd1", photo_id="ph1", detection_score=0.95,
            thumbnail_path="thumbs/fd1.jpg",
        )
        store.create_node(
            "FaceDetection", fd,
            drop_fields=["photo_id"],
            extra={"embedding": [0.0] * 512, "bounding_box": [10.0, 20.0, 110.0, 120.0]},
        )
        store.connect("HAS_FACE", "Photo", "ph1", "FaceDetection", "fd1")
        rows = store.query(
            "MATCH (ph:Photo)-[:HAS_FACE]->(fd:FaceDetection) RETURN fd.id"
        )
        assert len(rows) == 1
        assert rows[0]["id"] == "fd1"

    def test_connect_of_person(self, store: GraphStore):
        store.create_node("Person", Person(id="p1", name="Ahmad", relationship="grandson"))
        store.create_node("Photo", Photo(id="ph1", file_path="photos/1.jpg", label="test"))
        fd = FaceDetection(
            id="fd1", photo_id="ph1", detection_score=0.95,
            thumbnail_path="thumbs/fd1.jpg",
        )
        store.create_node("FaceDetection", fd, drop_fields=["photo_id"],
                          extra={"embedding": [0.0] * 512, "bounding_box": [0.0] * 4})
        store.connect("HAS_FACE", "Photo", "ph1", "FaceDetection", "fd1")
        store.connect("OF_PERSON", "FaceDetection", "fd1", "Person", "p1")
        rows = store.query(
            "MATCH (fd:FaceDetection)-[:OF_PERSON]->(p:Person) RETURN p.name"
        )
        assert len(rows) == 1
        assert rows[0]["name"] == "Ahmad"

    def test_add_connections_empty(self, store: GraphStore):
        count = store.add_connections("HAS_FACE", "Photo", "FaceDetection", [])
        assert count == 0


def _populate(store: GraphStore) -> None:
    """Populate a store with test data using the new schema."""
    store.add_nodes("Person", [
        Person(id="ahmad", name="Ahmad", relationship="grandson", description="Tall, brown eyes"),
        Person(id="dr_sarah", name="Dr. Sarah", relationship="doctor"),
    ])

    # Two photos of Ahmad, each with one FaceDetection
    for i, label in enumerate(["Ahmad age 5", "Ahmad age 30"], start=1):
        photo_id = f"ph{i}"
        face_id = f"fd{i}"
        store.create_node("Photo", Photo(id=photo_id, file_path=f"photos/{i}.jpg", label=label))
        store.create_node(
            "FaceDetection",
            FaceDetection(id=face_id, photo_id=photo_id, detection_score=0.95,
                          thumbnail_path=f"thumbs/{face_id}.jpg"),
            drop_fields=["photo_id"],
            extra={"embedding": [float(i)] * 512, "bounding_box": [0.0] * 4},
        )
        store.connect("HAS_FACE", "Photo", photo_id, "FaceDetection", face_id)
        store.connect("OF_PERSON", "FaceDetection", face_id, "Person", "ahmad")

    store.add_nodes("Memory", [
        Memory(id="m1", title="Park visits", description="Every Friday at the park",
               people_ids=["ahmad"]),
    ], drop_fields=["people_ids"])
    store.connect("HAS_MEMORY", "Person", "ahmad", "Memory", "m1")


class TestGraphQueries:
    def test_find_person_by_name(self, store: GraphStore):
        _populate(store)
        rows = store.query("MATCH (p:Person) WHERE p.name CONTAINS 'Ahmad' RETURN p.name")
        assert len(rows) == 1

    def test_person_photos_via_face(self, store: GraphStore):
        _populate(store)
        rows = store.query(
            "MATCH (fd:FaceDetection)-[:OF_PERSON]->(p:Person {id: 'ahmad'}), "
            "(ph:Photo)-[:HAS_FACE]->(fd) "
            "RETURN DISTINCT ph.label"
        )
        assert len(rows) == 2

    def test_person_memories(self, store: GraphStore):
        _populate(store)
        rows = store.query(
            "MATCH (p:Person {id: 'ahmad'})-[:HAS_MEMORY]->(m:Memory) RETURN m.title"
        )
        assert len(rows) == 1

    def test_list_people(self, store: GraphStore):
        _populate(store)
        rows = store.query("MATCH (p:Person) RETURN p.name, p.relationship ORDER BY p.name")
        assert len(rows) == 2
