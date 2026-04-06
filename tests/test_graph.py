"""Tests for graph schema, loader, and builder."""

import kglite

from backend.graph import loader, schema
from backend.models.graph import Memory, Person, Photo


class TestLoader:
    def test_add_nodes(self):
        g = kglite.KnowledgeGraph()
        people = [Person(id="p1", name="Ahmad", relationship="grandson")]
        result = loader.add_nodes(g, people, schema.PERSON)
        assert result["nodes_created"] == 1

    def test_add_nodes_empty(self):
        g = kglite.KnowledgeGraph()
        result = loader.add_nodes(g, [], schema.PERSON)
        assert result == {}

    def test_add_nodes_no_duplicates(self):
        g = kglite.KnowledgeGraph()
        people = [Person(id="p1", name="Ahmad", relationship="grandson")]
        loader.add_nodes(g, people, schema.PERSON)
        loader.add_nodes(g, people, schema.PERSON)
        result = g.cypher("MATCH (p:Person) RETURN count(p) AS c")
        assert result.to_df()["c"][0] == 1

    def test_add_nodes_drop_fields(self):
        g = kglite.KnowledgeGraph()
        photos = [Photo(id="ph1", person_id="p1", file_path="photos/p1/1.jpg", label="Young Ahmad")]
        loader.add_nodes(g, photos, schema.PHOTO, drop_fields=["person_id"])
        result = g.cypher('MATCH (ph:Photo {id: "ph1"}) RETURN ph.label')
        assert len(result) == 1

    def test_add_connections(self):
        g = kglite.KnowledgeGraph()
        loader.add_nodes(g, [Person(id="p1", name="Ahmad", relationship="grandson")], schema.PERSON)
        loader.add_nodes(
            g,
            [Photo(id="ph1", person_id="p1", file_path="photos/p1/1.jpg", label="Young Ahmad")],
            schema.PHOTO,
            drop_fields=["person_id"],
        )
        result = loader.add_connections(g, [("p1", "ph1")], schema.HAS_PHOTO)
        assert result["connections_created"] == 1

    def test_add_connections_empty(self):
        g = kglite.KnowledgeGraph()
        result = loader.add_connections(g, [], schema.HAS_PHOTO)
        assert result == {}


class TestGraphQueries:
    """Test Cypher queries against a built graph."""

    def _build_graph(self) -> kglite.KnowledgeGraph:
        g = kglite.KnowledgeGraph()

        people = [
            Person(
                id="ahmad", name="Ahmad", relationship="grandson", description="Tall, brown eyes"
            ),
            Person(id="dr_sarah", name="Dr. Sarah", relationship="doctor"),
        ]
        loader.add_nodes(g, people, schema.PERSON)

        photos = [
            Photo(
                id="ph1",
                person_id="ahmad",
                file_path="photos/ahmad/child.jpg",
                label="Ahmad age 5",
                age_era="child",
            ),
            Photo(
                id="ph2",
                person_id="ahmad",
                file_path="photos/ahmad/adult.jpg",
                label="Ahmad age 30",
                age_era="adult",
            ),
        ]
        loader.add_nodes(g, photos, schema.PHOTO, drop_fields=["person_id"])
        loader.add_connections(g, [("ahmad", "ph1"), ("ahmad", "ph2")], schema.HAS_PHOTO)

        memories = [
            Memory(
                id="m1",
                title="Park visits",
                description="Every Friday at the park",
                people_ids=["ahmad"],
            ),
        ]
        loader.add_nodes(g, memories, schema.MEMORY, drop_fields=["people_ids"])
        loader.add_connections(g, [("ahmad", "m1")], schema.HAS_MEMORY)

        return g

    def test_find_person_by_name(self):
        g = self._build_graph()
        result = g.cypher('MATCH (p:Person) WHERE p.name CONTAINS "Ahmad" RETURN p.name')
        assert len(result) == 1

    def test_person_photos(self):
        g = self._build_graph()
        result = g.cypher('MATCH (p:Person {id: "ahmad"})-[:HAS_PHOTO]->(ph:Photo) RETURN ph.label')
        assert len(result) == 2

    def test_person_memories(self):
        g = self._build_graph()
        result = g.cypher('MATCH (p:Person {id: "ahmad"})-[:HAS_MEMORY]->(m:Memory) RETURN m.title')
        assert len(result) == 1

    def test_list_people(self):
        g = self._build_graph()
        result = g.cypher("MATCH (p:Person) RETURN p.name, p.relationship ORDER BY p.name")
        assert len(result) == 2
