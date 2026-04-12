"""Tests for face clustering — DBSCAN, merge hints, and cluster merging.

No InsightFace dependency. Uses synthetic embeddings so tests run fast
and without GPU/model weights.
"""

import datetime as dt

import numpy as np
import pytest

from backend.vision.clustering import (
    Cluster,
    apply_merges,
    merge_cluster_pair,
    validate_merge,
)


def _make_cluster(
    cluster_id: str,
    face_ids: list[str],
    centroid: list[float] | None = None,
    date_range: tuple[dt.date, dt.date] | None = None,
) -> Cluster:
    """Build a test Cluster with a random centroid if not provided."""
    if centroid is None:
        vec = np.random.default_rng(abs(hash(cluster_id))).standard_normal(512).astype(np.float32)
        vec /= np.linalg.norm(vec)
        centroid = vec.tolist()
    return Cluster(
        cluster_id=cluster_id,
        face_ids=face_ids,
        centroid=centroid,
        representative_thumbnails=[f"thumbs/{fid}.jpg" for fid in face_ids[:3]],
        date_range=date_range,
    )


def _make_detections(
    face_photo_map: dict[str, str],
    embedding_dim: int = 512,
) -> list[dict]:
    """Build detection dicts with random embeddings for each face."""
    rng = np.random.default_rng(42)
    detections = []
    for face_id, photo_id in face_photo_map.items():
        vec = rng.standard_normal(embedding_dim).astype(np.float32)
        vec /= np.linalg.norm(vec)
        detections.append({
            "face_id": face_id,
            "photo_id": photo_id,
            "embedding": vec.tolist(),
            "thumbnail_path": f"thumbs/{face_id}.jpg",
        })
    return detections


# --- validate_merge ---


class TestValidateMerge:
    def test_no_conflict(self):
        a = _make_cluster("cl_a", ["f1", "f2"])
        b = _make_cluster("cl_b", ["f3", "f4"])
        face_photos = {"f1": "ph1", "f2": "ph2", "f3": "ph3", "f4": "ph4"}
        assert validate_merge(a, b, face_photos) is None

    def test_rejects_co_occurring(self):
        a = _make_cluster("cl_a", ["f1", "f2"])
        b = _make_cluster("cl_b", ["f3", "f4"])
        # f1 and f3 come from the same photo — merge would be invalid
        face_photos = {"f1": "ph1", "f2": "ph2", "f3": "ph1", "f4": "ph4"}
        error = validate_merge(a, b, face_photos)
        assert error is not None
        assert "ph1" in error

    def test_disjoint_photos_ok(self):
        a = _make_cluster("cl_a", ["f1"])
        b = _make_cluster("cl_b", ["f2"])
        face_photos = {"f1": "ph1", "f2": "ph2"}
        assert validate_merge(a, b, face_photos) is None


# --- merge_cluster_pair ---


class TestMergeClusterPair:
    def test_combines_face_ids(self):
        a = _make_cluster("cl_a", ["f1", "f2"])
        b = _make_cluster("cl_b", ["f3"])
        detections = _make_detections({"f1": "ph1", "f2": "ph2", "f3": "ph3"})
        face_embeddings = {d["face_id"]: d["embedding"] for d in detections}
        face_thumbnails = {d["face_id"]: d["thumbnail_path"] for d in detections}
        face_photos = {d["face_id"]: d["photo_id"] for d in detections}

        merged = merge_cluster_pair(a, b, face_embeddings, face_thumbnails, face_photos)
        assert set(merged.face_ids) == {"f1", "f2", "f3"}

    def test_surviving_cluster_id(self):
        a = _make_cluster("cl_a", ["f1"])
        b = _make_cluster("cl_b", ["f2"])
        detections = _make_detections({"f1": "ph1", "f2": "ph2"})
        face_embeddings = {d["face_id"]: d["embedding"] for d in detections}
        face_thumbnails = {d["face_id"]: d["thumbnail_path"] for d in detections}
        face_photos = {d["face_id"]: d["photo_id"] for d in detections}

        merged = merge_cluster_pair(a, b, face_embeddings, face_thumbnails, face_photos)
        assert merged.cluster_id == "cl_a"

    def test_recomputes_centroid(self):
        # Two clusters with known embeddings — centroid should be the normalized mean
        a = _make_cluster("cl_a", ["f1"])
        b = _make_cluster("cl_b", ["f2"])
        detections = _make_detections({"f1": "ph1", "f2": "ph2"})
        face_embeddings = {d["face_id"]: d["embedding"] for d in detections}
        face_thumbnails = {d["face_id"]: d["thumbnail_path"] for d in detections}
        face_photos = {d["face_id"]: d["photo_id"] for d in detections}

        merged = merge_cluster_pair(a, b, face_embeddings, face_thumbnails, face_photos)

        # Verify centroid is L2-normalized
        centroid = np.array(merged.centroid)
        assert abs(np.linalg.norm(centroid) - 1.0) < 1e-5

        # Verify it's the normalized mean of both embeddings
        emb1 = np.array(face_embeddings["f1"])
        emb2 = np.array(face_embeddings["f2"])
        emb1 /= np.linalg.norm(emb1)
        emb2 /= np.linalg.norm(emb2)
        expected_mean = (emb1 + emb2) / 2
        expected = expected_mean / np.linalg.norm(expected_mean)
        np.testing.assert_allclose(centroid, expected, atol=1e-5)

    def test_merges_date_range(self):
        a = _make_cluster(
            "cl_a", ["f1"],
            date_range=(dt.date(2010, 1, 1), dt.date(2012, 6, 15)),
        )
        b = _make_cluster(
            "cl_b", ["f2"],
            date_range=(dt.date(2015, 3, 1), dt.date(2020, 12, 31)),
        )
        detections = _make_detections({"f1": "ph1", "f2": "ph2"})
        face_embeddings = {d["face_id"]: d["embedding"] for d in detections}
        face_thumbnails = {d["face_id"]: d["thumbnail_path"] for d in detections}
        face_photos = {d["face_id"]: d["photo_id"] for d in detections}
        photo_dates = {"ph1": dt.date(2010, 1, 1), "ph2": dt.date(2020, 12, 31)}

        merged = merge_cluster_pair(
            a, b, face_embeddings, face_thumbnails, face_photos,
            photo_dates=photo_dates,
        )
        assert merged.date_range == (dt.date(2010, 1, 1), dt.date(2020, 12, 31))

    def test_no_dates_gives_none(self):
        a = _make_cluster("cl_a", ["f1"])
        b = _make_cluster("cl_b", ["f2"])
        detections = _make_detections({"f1": "ph1", "f2": "ph2"})
        face_embeddings = {d["face_id"]: d["embedding"] for d in detections}
        face_thumbnails = {d["face_id"]: d["thumbnail_path"] for d in detections}
        face_photos = {d["face_id"]: d["photo_id"] for d in detections}

        merged = merge_cluster_pair(a, b, face_embeddings, face_thumbnails, face_photos)
        assert merged.date_range is None


# --- apply_merges ---


class TestApplyMerges:
    def test_empty_merges_returns_original(self):
        clusters = [_make_cluster("cl_a", ["f1"]), _make_cluster("cl_b", ["f2"])]
        detections = _make_detections({"f1": "ph1", "f2": "ph2"})
        result = apply_merges(clusters, [], detections)
        assert len(result) == 2

    def test_single_merge(self):
        clusters = [
            _make_cluster("cl_a", ["f1"]),
            _make_cluster("cl_b", ["f2"]),
            _make_cluster("cl_c", ["f3"]),
        ]
        detections = _make_detections({"f1": "ph1", "f2": "ph2", "f3": "ph3"})
        result = apply_merges(clusters, [["cl_a", "cl_b"]], detections)
        assert len(result) == 2
        merged = next(c for c in result if c.cluster_id == "cl_a")
        assert set(merged.face_ids) == {"f1", "f2"}

    def test_transitive_merge(self):
        clusters = [
            _make_cluster("cl_a", ["f1"]),
            _make_cluster("cl_b", ["f2"]),
            _make_cluster("cl_c", ["f3"]),
        ]
        detections = _make_detections({"f1": "ph1", "f2": "ph2", "f3": "ph3"})
        # A absorbs B, then B absorbs C → C should end up in A
        result = apply_merges(clusters, [["cl_a", "cl_b"], ["cl_b", "cl_c"]], detections)
        assert len(result) == 1
        assert result[0].cluster_id == "cl_a"
        assert set(result[0].face_ids) == {"f1", "f2", "f3"}

    def test_co_occurrence_raises(self):
        clusters = [
            _make_cluster("cl_a", ["f1"]),
            _make_cluster("cl_b", ["f2"]),
        ]
        # f1 and f2 share a photo — merge should fail
        detections = _make_detections({"f1": "ph_shared", "f2": "ph_shared"})
        with pytest.raises(ValueError, match="Cannot merge"):
            apply_merges(clusters, [["cl_a", "cl_b"]], detections)

    def test_unknown_cluster_skipped(self):
        clusters = [_make_cluster("cl_a", ["f1"])]
        detections = _make_detections({"f1": "ph1"})
        # Merging with a nonexistent cluster should be silently skipped
        result = apply_merges(clusters, [["cl_a", "cl_nonexistent"]], detections)
        assert len(result) == 1
        assert result[0].cluster_id == "cl_a"

    def test_self_merge_noop(self):
        clusters = [_make_cluster("cl_a", ["f1"])]
        detections = _make_detections({"f1": "ph1"})
        result = apply_merges(clusters, [["cl_a", "cl_a"]], detections)
        assert len(result) == 1
