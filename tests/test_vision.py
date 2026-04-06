"""Tests for vision module — face embedding and search pipeline.

Uses FG-NET fixture images:
  - face_ahmad.jpg (001A22.JPG) — clear face, should embed successfully
  - face_nodetect.jpg (001A33.JPG) — no face detected by InsightFace
"""

from pathlib import Path

import kglite
import pytest

from backend.graph import loader, schema
from backend.graph.queries import cypher_dicts
from backend.models.graph import Person, Photo
from backend.vision import FaceEmbedder
from backend.vision.search import (
    CONFIDENCE_HIGH,
    CONFIDENCE_LOW,
    CandidateContext,
    get_candidate_context,
    search_by_vector,
)

FIXTURES = Path(__file__).parent / "fixtures"
FACE_GOOD = str(FIXTURES / "face_ahmad.jpg")
FACE_NODETECT = str(FIXTURES / "face_nodetect.jpg")


@pytest.fixture(scope="module")
def embedder() -> FaceEmbedder:
    """Shared embedder — model loads once for all tests in this module."""
    return FaceEmbedder()


# --- FaceEmbedder ---


class TestFaceEmbedder:
    def test_embed_returns_512_dim_vector(self, embedder: FaceEmbedder):
        vec = embedder.embed(FACE_GOOD)
        assert vec is not None
        assert len(vec) == 512
        assert all(isinstance(v, float) for v in vec)

    def test_embed_no_face_returns_none(self, embedder: FaceEmbedder):
        vec = embedder.embed(FACE_NODETECT)
        assert vec is None

    def test_embed_missing_file_returns_none(self, embedder: FaceEmbedder):
        vec = embedder.embed("/nonexistent/path.jpg")
        assert vec is None

    def test_embed_bytes(self, embedder: FaceEmbedder):
        data = Path(FACE_GOOD).read_bytes()
        vec = embedder.embed_bytes(data)
        assert vec is not None
        assert len(vec) == 512

    def test_embed_bytes_no_face(self, embedder: FaceEmbedder):
        data = Path(FACE_NODETECT).read_bytes()
        vec = embedder.embed_bytes(data)
        assert vec is None

    def test_embed_bytes_garbage_returns_none(self, embedder: FaceEmbedder):
        vec = embedder.embed_bytes(b"not an image")
        assert vec is None

    def test_embed_batch(self, embedder: FaceEmbedder):
        results = embedder.embed_batch([FACE_GOOD, FACE_NODETECT])
        assert FACE_GOOD in results
        assert FACE_NODETECT not in results

    def test_embed_deterministic(self, embedder: FaceEmbedder):
        """Same image should produce the same embedding."""
        vec1 = embedder.embed(FACE_GOOD)
        vec2 = embedder.embed(FACE_GOOD)
        assert vec1 == vec2

    def test_embed_path_and_bytes_match(self, embedder: FaceEmbedder):
        """embed() and embed_bytes() should produce the same vector for the same image."""
        vec_path = embedder.embed(FACE_GOOD)
        vec_bytes = embedder.embed_bytes(Path(FACE_GOOD).read_bytes())
        assert vec_path is not None
        assert vec_bytes is not None
        # Allow small floating point differences from different decode paths
        assert all(abs(a - b) < 1e-5 for a, b in zip(vec_path, vec_bytes))


# --- search_by_vector ---


def _build_test_kg(embedder: FaceEmbedder) -> kglite.KnowledgeGraph:
    """Build a small KG with one person and one embedded photo."""
    kg = kglite.KnowledgeGraph()

    person = Person(id="p_test", name="Ahmad", relationship="grandson", description="Loves football")
    loader.add_nodes(kg, [person], schema.PERSON)

    photo = Photo(id="ph_test", person_id="p_test", file_path=FACE_GOOD, label="Ahmad age 22")
    loader.add_nodes(kg, [photo], schema.PHOTO, drop_fields=["person_id"], extra_columns={"face": "face"})
    loader.add_connections(kg, [("p_test", "ph_test")], schema.HAS_PHOTO)

    vec = embedder.embed(FACE_GOOD)
    assert vec is not None
    kg.set_embeddings("Photo", "face", {"ph_test": vec})

    return kg


class TestSearchByVector:
    def test_exact_match_returns_score_1(self, embedder: FaceEmbedder):
        kg = _build_test_kg(embedder)
        vec = embedder.embed(FACE_GOOD)
        candidates = search_by_vector(kg, vec)
        assert len(candidates) == 1
        assert candidates[0].person_id == "p_test"
        assert candidates[0].person_name == "Ahmad"
        assert candidates[0].score == pytest.approx(1.0, abs=0.01)
        assert candidates[0].confidence_tier == "high"

    def test_no_embeddings_returns_empty(self, embedder: FaceEmbedder):
        kg = kglite.KnowledgeGraph()
        vec = embedder.embed(FACE_GOOD)
        candidates = search_by_vector(kg, vec)
        assert candidates == []

    def test_random_vector_returns_no_candidates(self, embedder: FaceEmbedder):
        """A random vector shouldn't match above the confidence threshold."""
        import random

        kg = _build_test_kg(embedder)
        random_vec = [random.gauss(0, 1) for _ in range(512)]
        candidates = search_by_vector(kg, random_vec)
        # Random vectors should score well below CONFIDENCE_LOW (0.4)
        assert all(c.score < CONFIDENCE_LOW for c in candidates)


# --- get_candidate_context ---


class TestGetCandidateContext:
    def test_returns_profile_and_memories(self, embedder: FaceEmbedder):
        kg = _build_test_kg(embedder)

        # Add a memory
        from backend.models.graph import Memory

        mem = Memory(id="m_test", title="Park visits", description="Football in the garden", people_ids=["p_test"])
        loader.add_nodes(kg, [mem], schema.MEMORY, drop_fields=["people_ids"])
        loader.add_connections(kg, [("p_test", "m_test")], schema.HAS_MEMORY)

        vec = embedder.embed(FACE_GOOD)
        candidates = search_by_vector(kg, vec)
        contexts = get_candidate_context(kg, candidates)

        assert len(contexts) == 1
        ctx = contexts[0]
        assert isinstance(ctx, CandidateContext)
        assert ctx.relationship == "grandson"
        assert ctx.description == "Loves football"
        assert len(ctx.memories) == 1
        assert ctx.memories[0]["title"] == "Park visits"

    def test_to_prompt_str_contains_key_info(self, embedder: FaceEmbedder):
        kg = _build_test_kg(embedder)
        vec = embedder.embed(FACE_GOOD)
        candidates = search_by_vector(kg, vec)
        contexts = get_candidate_context(kg, candidates)

        prompt = contexts[0].to_prompt_str()
        assert "Ahmad" in prompt
        assert "grandson" in prompt
        assert "high" in prompt
