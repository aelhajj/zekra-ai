"""Tests for the LangGraph ingest pipeline.

Uses a real Kuzu GraphStore (from conftest) but mocks FaceEmbedder,
extract_metadata, and search_by_vector so tests don't need InsightFace
models or HNSW-indexed data.  The graph logic — routing, interrupt /
resume, KG mutations, file cleanup — is tested end-to-end.
"""

import uuid
from pathlib import Path
from unittest.mock import MagicMock, patch

from langgraph.checkpoint.memory import MemorySaver
from langgraph.types import Command

from backend.graph.store import GraphStore
from backend.models.graph import Person
from backend.pipelines.ingest import build_ingest_graph
from backend.vision.embedder import DetectedFace
from backend.vision.search import FaceCandidate

# --- Helpers ---


def _fake_embedding(seed: int = 0) -> list[float]:
    """Deterministic 512-d fake embedding."""
    return [float(seed + i) / 512.0 for i in range(512)]


def _fake_detection(
    face_id: str,
    photo_id: str,
    embedding_seed: int = 0,
    thumbnail_path: str = "/tmp/fake_thumb.jpg",
) -> DetectedFace:
    return DetectedFace(
        face_id=face_id,
        photo_id=photo_id,
        detection_score=0.99,
        bounding_box=[10.0, 20.0, 110.0, 120.0],
        embedding=_fake_embedding(embedding_seed),
        thumbnail_path=thumbnail_path,
    )


def _make_config() -> dict:
    return {"configurable": {"thread_id": uuid.uuid4().hex}}


def _build(store, embedder, thumbnails_root):
    return build_ingest_graph(
        store=store,
        embedder=embedder,
        thumbnails_root=thumbnails_root,
        checkpointer=MemorySaver(),
    )


# Patch targets — module-level imports inside backend.pipelines.ingest
_PATCH_SEARCH = "backend.pipelines.ingest.search_by_vector"
_PATCH_EXIF = "backend.pipelines.ingest.extract_metadata"


# --- All auto-assigned → skip review ---


class TestAllAutoAssigned:
    """When every face clears AUTO_ASSIGN_HIGH, the graph routes to END."""

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_skips_review(self, _exif, mock_search, store: GraphStore, tmp_path: Path):
        photo = tmp_path / "family.jpg"
        photo.write_bytes(b"fake")

        store.create_node(
            "Person", Person(id="p_grandma", name="Grandma", relationship="grandmother")
        )

        embedder = MagicMock()
        embedder.detect_all.return_value = [
            _fake_detection("fd_1", "ph_family", thumbnail_path=str(tmp_path / "t1.jpg")),
        ]

        mock_search.return_value = [
            FaceCandidate(person_id="p_grandma", person_name="Grandma", face_id="fd_ref", score=0.85),
        ]

        graph = _build(store, embedder, tmp_path / "thumbs")
        result = graph.invoke(
            {"photos_in": [{"path": str(photo), "label": "Eid"}]},
            _make_config(),
        )

        assert result["auto_assigned"] == ["fd_1"]
        assert result["clusters"] == []
        assert "labels" not in result

        # OF_PERSON edge written by auto_assign
        rows = store.query(
            "MATCH (fd:FaceDetection {id: 'fd_1'})-[:OF_PERSON]->(p:Person) RETURN p.id"
        )
        assert len(rows) == 1
        assert rows[0]["id"] == "p_grandma"


# --- Review path: interrupt + resume ---


class TestReviewPath:
    """Faces below threshold → clusters → interrupt → caregiver labels → persist."""

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_assign_existing_person(self, _exif, mock_search, store: GraphStore, tmp_path: Path):
        photo = tmp_path / "party.jpg"
        photo.write_bytes(b"fake")

        store.create_node(
            "Person", Person(id="p_uncle", name="Uncle Ali", relationship="uncle")
        )

        embedder = MagicMock()
        embedder.detect_all.return_value = [
            _fake_detection("fd_2", "ph_party", thumbnail_path=str(tmp_path / "t2.jpg")),
        ]

        # Low score → won't auto-assign
        mock_search.return_value = [
            FaceCandidate(person_id="p_uncle", person_name="Uncle Ali", face_id="fd_ref", score=0.55),
        ]

        graph = _build(store, embedder, tmp_path / "thumbs")
        config = _make_config()

        graph.invoke(
            {"photos_in": [{"path": str(photo), "label": "party"}]},
            config,
        )

        # Should be interrupted at await_review
        state = graph.get_state(config)
        assert state.next == ("await_review",)
        assert any(t.interrupts for t in state.tasks)

        cluster_id = state.values["clusters"][0]["cluster_id"]

        # Resume: assign to existing person
        graph.invoke(Command(resume={"merges": [], "labels": {cluster_id: "p_uncle"}}), config)

        rows = store.query(
            "MATCH (fd:FaceDetection {id: 'fd_2'})-[:OF_PERSON]->(p:Person) RETURN p.id"
        )
        assert len(rows) == 1
        assert rows[0]["id"] == "p_uncle"

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_create_new_person(self, _exif, mock_search, store: GraphStore, tmp_path: Path):
        photo = tmp_path / "stranger.jpg"
        photo.write_bytes(b"fake")

        embedder = MagicMock()
        embedder.detect_all.return_value = [
            _fake_detection("fd_3", "ph_stranger", thumbnail_path=str(tmp_path / "t3.jpg")),
        ]
        mock_search.return_value = []

        graph = _build(store, embedder, tmp_path / "thumbs")
        config = _make_config()

        graph.invoke(
            {"photos_in": [{"path": str(photo), "label": "who?"}]},
            config,
        )

        state = graph.get_state(config)
        cluster_id = state.values["clusters"][0]["cluster_id"]

        graph.invoke(Command(resume={"merges": [], "labels": {cluster_id: "new:Fatima"}}), config)

        rows = store.query(
            "MATCH (fd:FaceDetection {id: 'fd_3'})-[:OF_PERSON]->(p:Person) "
            "RETURN p.name, p.relationship"
        )
        assert len(rows) == 1
        assert rows[0]["name"] == "Fatima"
        assert rows[0]["relationship"] == "unknown"


# --- Discard path ---


class TestDiscardPath:
    """Skipped clusters have faces deleted and empty photos pruned."""

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_skip_deletes_face_and_prunes_photo(
        self, _exif, mock_search, store: GraphStore, tmp_path: Path,
    ):
        photo = tmp_path / "blurry.jpg"
        photo.write_bytes(b"fake")
        thumb = tmp_path / "t4.jpg"
        thumb.write_bytes(b"thumb")

        embedder = MagicMock()
        embedder.detect_all.return_value = [
            _fake_detection("fd_4", "ph_blurry", thumbnail_path=str(thumb)),
        ]
        mock_search.return_value = []

        graph = _build(store, embedder, tmp_path / "thumbs")
        config = _make_config()

        graph.invoke(
            {"photos_in": [{"path": str(photo), "label": "bad"}]},
            config,
        )

        state = graph.get_state(config)
        cluster_id = state.values["clusters"][0]["cluster_id"]

        graph.invoke(Command(resume={"merges": [], "labels": {cluster_id: "skip"}}), config)

        # FaceDetection deleted
        assert store.query("MATCH (fd:FaceDetection {id: 'fd_4'}) RETURN fd.id") == []
        # Thumbnail deleted
        assert not thumb.exists()
        # Photo pruned (its only face was discarded)
        assert store.query("MATCH (p:Photo {id: 'ph_blurry'}) RETURN p.id") == []
        # Photo file deleted
        assert not photo.exists()

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_unlabeled_cluster_treated_as_skip(
        self, _exif, mock_search, store: GraphStore, tmp_path: Path,
    ):
        """Clusters absent from the labels dict default to 'skip'.

        LangGraph treats ``Command(resume={})`` (empty dict) as no-op,
        so we resume with a dict that has a key not matching any cluster.
        The real cluster is unlabeled and should still be discarded.
        """
        photo = tmp_path / "misc.jpg"
        photo.write_bytes(b"fake")

        embedder = MagicMock()
        embedder.detect_all.return_value = [
            _fake_detection("fd_5", "ph_misc", thumbnail_path=str(tmp_path / "t5.jpg")),
        ]
        mock_search.return_value = []

        graph = _build(store, embedder, tmp_path / "thumbs")
        config = _make_config()

        graph.invoke(
            {"photos_in": [{"path": str(photo), "label": ""}]},
            config,
        )

        # Resume with labels that don't mention the real cluster_id.
        # The unmentioned cluster defaults to "skip" in discard_unlabeled.
        graph.invoke(Command(resume={"merges": [], "labels": {"nonexistent_cluster": "p_whoever"}}), config)

        assert store.query("MATCH (fd:FaceDetection {id: 'fd_5'}) RETURN fd.id") == []


# --- Zero faces ---


class TestZeroFaces:
    """Photos with no detected faces are cleaned up by the detect node."""

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_zero_faces_deletes_photo(
        self, _exif, mock_search, store: GraphStore, tmp_path: Path,
    ):
        photo = tmp_path / "scenery.jpg"
        photo.write_bytes(b"fake")

        embedder = MagicMock()
        embedder.detect_all.return_value = []

        graph = _build(store, embedder, tmp_path / "thumbs")
        result = graph.invoke(
            {"photos_in": [{"path": str(photo), "label": "sunset"}]},
            _make_config(),
        )

        assert result["detections"] == []
        assert store.query("MATCH (p:Photo {id: 'ph_scenery'}) RETURN p.id") == []
        assert not photo.exists()


# --- Mixed batch ---


class TestMixedBatch:
    """Multiple photos: some auto-assigned, some needing review."""

    @patch(_PATCH_SEARCH)
    @patch(_PATCH_EXIF, return_value={})
    def test_mixed_auto_assign_and_review(
        self, _exif, mock_search, store: GraphStore, tmp_path: Path,
    ):
        photo_a = tmp_path / "a.jpg"
        photo_a.write_bytes(b"fake")
        photo_b = tmp_path / "b.jpg"
        photo_b.write_bytes(b"fake")

        store.create_node(
            "Person", Person(id="p_mom", name="Mom", relationship="mother")
        )

        face_a = _fake_detection("fd_a", "ph_a", embedding_seed=0, thumbnail_path=str(tmp_path / "ta.jpg"))
        face_b = _fake_detection("fd_b", "ph_b", embedding_seed=100, thumbnail_path=str(tmp_path / "tb.jpg"))

        embedder = MagicMock()
        # detect_all is called once per photo
        embedder.detect_all.side_effect = [[face_a], [face_b]]

        # face_a → high match (auto-assign), face_b → no match (review)
        def search_side_effect(store, query_vec, top_k=3, labeled_only=True):
            if query_vec == face_a.embedding:
                return [FaceCandidate(person_id="p_mom", person_name="Mom", face_id="fd_ref", score=0.90)]
            return []

        mock_search.side_effect = search_side_effect

        graph = _build(store, embedder, tmp_path / "thumbs")
        config = _make_config()

        graph.invoke(
            {"photos_in": [
                {"path": str(photo_a), "label": "a"},
                {"path": str(photo_b), "label": "b"},
            ]},
            config,
        )

        state = graph.get_state(config)

        # face_a auto-assigned, face_b in a cluster awaiting review
        assert state.values["auto_assigned"] == ["fd_a"]
        assert len(state.values["clusters"]) == 1
        assert state.values["clusters"][0]["face_ids"] == ["fd_b"]

        cluster_id = state.values["clusters"][0]["cluster_id"]

        # Resume: create new person for face_b
        graph.invoke(Command(resume={"merges": [], "labels": {cluster_id: "new:Cousin Rami"}}), config)

        # face_a linked to Mom
        rows_a = store.query(
            "MATCH (fd:FaceDetection {id: 'fd_a'})-[:OF_PERSON]->(p:Person) RETURN p.name"
        )
        assert rows_a[0]["name"] == "Mom"

        # face_b linked to new person
        rows_b = store.query(
            "MATCH (fd:FaceDetection {id: 'fd_b'})-[:OF_PERSON]->(p:Person) RETURN p.name"
        )
        assert rows_b[0]["name"] == "Cousin Rami"
