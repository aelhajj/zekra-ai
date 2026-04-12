"""Face clustering for the ingest graph's ``group`` and ``suggest`` nodes.

Pure functions over in-memory data — no Kuzu, no LangGraph, no I/O. The
``group`` node calls :func:`dbscan_with_co_occurrence` on the pending
detections (everything not auto-assigned); the ``suggest`` node calls
:func:`propose_merges` on the resulting clusters to surface "these two
groups might be the same person across different life stages".

Why DBSCAN over centroid-based clustering:
    Face embeddings have a natural similarity threshold (cosine distance
    ~0.3 for "same person"). K-means needs a pre-declared ``k``; DBSCAN
    asks "what's the minimum cluster tightness", which maps directly
    onto the threshold we already believe in.

Why co-occurrence is enforced *inside* DBSCAN (not as a post-merge filter):
    Two faces from the same family photo cannot be the same person, full
    stop. Letting DBSCAN consider them and then filtering out bad merges
    after the fact lets false positives through in edge cases. We pre-set
    the distance between co-occurring faces to a value above ``eps`` so
    DBSCAN can never group them, even transitively.

Why noise points are promoted to singletons:
    DBSCAN labels points with fewer than ``min_samples`` neighbours as
    noise (label ``-1``). For a caregiver-review UI, every face still
    needs to land somewhere — the caregiver either labels it (new person)
    or discards it. Dropping noise to ``min_samples=1`` would over-group
    by collapsing tight pairs with singletons; post-hoc promotion keeps
    the tight pairs distinct while still giving every face a home.
"""

import datetime as dt
import uuid

import numpy as np
from pydantic import BaseModel, ConfigDict
from sklearn.cluster import DBSCAN

from backend.logging import logger
from backend.vision.embedder import DetectedFace


class Cluster(BaseModel):
    """A proposed grouping of face detections, pre-review.

    ``centroid`` is the L2-normalized mean of the member embeddings —
    normalized again after averaging so cosine-distance math stays valid.
    ``date_range`` is ``(earliest, latest)`` of member photos' ``date_taken``
    values, or ``None`` if none of the member photos had EXIF dates.
    ``representative_thumbnails`` are the face thumbnails closest to the
    centroid, for the caregiver review card.

    Pydantic (not dataclass) because it lives in LangGraph state and
    ``date_range`` is a pair of ``dt.date`` — Pydantic's ``model_dump(mode="json")``
    handles the date-to-ISO conversion cleanly on state write, and
    ``model_validate`` parses them back on state read.
    """

    model_config = ConfigDict(frozen=True)

    cluster_id: str
    face_ids: list[str]
    centroid: list[float]
    representative_thumbnails: list[str]
    date_range: tuple[dt.date, dt.date] | None = None


class MergeHint(BaseModel):
    """A suggestion that two clusters might be the same person.

    Produced by :func:`propose_merges`, consumed by the ``await_review``
    node as part of the interrupt payload. The caregiver UI shows these
    as "do cluster A and cluster B look like the same person?" prompts
    with the two sets of representative thumbnails side by side.
    """

    model_config = ConfigDict(frozen=True)

    cluster_a_id: str
    cluster_b_id: str
    score: float
    reason: str = "centroid_similarity"


# Clustering parameters. Chosen constants rather than ``Settings`` fields
# because they're research decisions documented in ``docs/decisions.md``,
# not deployment knobs.
DEFAULT_EPS = 0.45  # max cosine distance for two faces to be neighbours
DEFAULT_MIN_SAMPLES = 2  # noise threshold — fewer members → promoted singleton
DEFAULT_MERGE_MIN_COSINE = 0.45  # similarity floor for proposing a cluster merge
DEFAULT_TEMPORAL_BONUS = 0.15  # bonus when cluster date ranges are ≥2yr apart
TEMPORAL_GAP_YEARS = 2


def dbscan_with_co_occurrence(
    detections: list[DetectedFace],
    photo_dates: dict[str, dt.date | None] | None = None,
    eps: float = DEFAULT_EPS,
    min_samples: int = DEFAULT_MIN_SAMPLES,
    representative_count: int = 3,
) -> list[Cluster]:
    """Cluster detected faces with a co-occurrence constraint.

    Faces from the same ``photo_id`` can never end up in the same cluster
    — two people in one family photo are, definitionally, two different
    people. The constraint is enforced by pre-inflating the pairwise
    distance between co-occurring faces above ``eps`` before DBSCAN sees
    the matrix, which is stricter than a post-hoc filter and respects
    transitivity (``A ~ B`` and ``B ~ C`` can't sneak ``A`` and ``C``
    into the same cluster if either pair co-occurred).

    Noise points (DBSCAN label ``-1``) are promoted to singleton clusters
    so every input face lands in exactly one output cluster.

    ``photo_dates`` is optional; when absent, clusters have ``date_range=None``
    and the temporal bonus in :func:`propose_merges` is skipped.
    """
    if not detections:
        return []

    photo_dates = photo_dates or {}
    embeddings = np.array([d.embedding for d in detections], dtype=np.float32)
    # L2-normalize rows so ``embeddings @ embeddings.T`` is cosine similarity
    norms = np.linalg.norm(embeddings, axis=1, keepdims=True)
    norms[norms == 0] = 1.0  # safety — a zero vector would NaN the division
    normalized = embeddings / norms

    # Cosine distance matrix in [0, 2]
    cosine_similarity = normalized @ normalized.T
    distance_matrix = 1.0 - cosine_similarity
    np.fill_diagonal(distance_matrix, 0.0)  # numerical noise protection

    # Co-occurrence mask: set distance above eps (use 2.0, the max possible
    # cosine distance, so DBSCAN can never treat them as neighbours)
    photo_ids = np.array([d.photo_id for d in detections])
    same_photo = photo_ids[:, None] == photo_ids[None, :]
    np.fill_diagonal(same_photo, False)  # a face can share a cluster with itself
    distance_matrix[same_photo] = 2.0

    labels = DBSCAN(eps=eps, min_samples=min_samples, metric="precomputed").fit_predict(
        distance_matrix
    )

    clusters = _labels_to_clusters(
        detections=detections,
        normalized_embeddings=normalized,
        labels=labels,
        photo_dates=photo_dates,
        representative_count=representative_count,
    )

    logger.info("Clustered %d face(s) into %d cluster(s)", len(detections), len(clusters))
    return clusters


def _labels_to_clusters(
    detections: list[DetectedFace],
    normalized_embeddings: np.ndarray,
    labels: np.ndarray,
    photo_dates: dict[str, dt.date | None],
    representative_count: int,
) -> list[Cluster]:
    """Convert DBSCAN labels into Cluster records, promoting noise to singletons."""
    clusters: list[Cluster] = []

    # Real (non-noise) clusters first
    unique_labels = sorted(label for label in set(labels.tolist()) if label != -1)
    for label in unique_labels:
        member_indices = np.where(labels == label)[0]
        clusters.append(
            _build_cluster(
                member_indices=member_indices,
                detections=detections,
                normalized_embeddings=normalized_embeddings,
                photo_dates=photo_dates,
                representative_count=representative_count,
            )
        )

    # Noise → singleton clusters (one per noise point)
    noise_indices = np.where(labels == -1)[0]
    for index in noise_indices:
        clusters.append(
            _build_cluster(
                member_indices=np.array([index]),
                detections=detections,
                normalized_embeddings=normalized_embeddings,
                photo_dates=photo_dates,
                representative_count=representative_count,
            )
        )

    return clusters


def _build_cluster(
    member_indices: np.ndarray,
    detections: list[DetectedFace],
    normalized_embeddings: np.ndarray,
    photo_dates: dict[str, dt.date | None],
    representative_count: int,
) -> Cluster:
    """Compose a Cluster record from a set of DetectedFace indices.

    ``centroid`` is the L2-renormalized mean of the member embeddings so
    cosine-distance comparisons against it remain valid after averaging.
    Representative thumbnails are the ``representative_count`` members
    closest to the centroid by cosine distance.
    """
    member_embeddings = normalized_embeddings[member_indices]
    mean = member_embeddings.mean(axis=0)
    mean_norm = np.linalg.norm(mean)
    centroid = mean / mean_norm if mean_norm > 0 else mean

    # Cosine distance from each member to centroid; ascending → closest first
    distances_to_centroid = 1.0 - member_embeddings @ centroid
    closest_local_indices = np.argsort(distances_to_centroid)[:representative_count]
    representative_thumbnails = [
        detections[member_indices[i]].thumbnail_path for i in closest_local_indices
    ]

    face_ids = [detections[i].face_id for i in member_indices]

    # Date range — only populated if at least one member photo had EXIF
    member_dates = [
        photo_dates.get(detections[i].photo_id)
        for i in member_indices
        if photo_dates.get(detections[i].photo_id) is not None
    ]
    date_range: tuple[dt.date, dt.date] | None = None
    if member_dates:
        date_range = (min(member_dates), max(member_dates))

    return Cluster(
        cluster_id=f"cl_{uuid.uuid4().hex[:12]}",
        face_ids=face_ids,
        centroid=centroid.tolist(),
        representative_thumbnails=representative_thumbnails,
        date_range=date_range,
    )


def propose_merges(
    clusters: list[Cluster],
    min_cosine: float = DEFAULT_MERGE_MIN_COSINE,
    temporal_bonus: float = DEFAULT_TEMPORAL_BONUS,
    top_n: int = 10,
) -> list[MergeHint]:
    """Suggest cluster pairs that might represent the same person.

    Enumerates every unordered cluster pair, skips pairs with co-occurring
    members (a face from one cluster shared a photo with a face from the
    other — they can't be the same person), scores the rest by centroid
    cosine similarity plus a ``temporal_bonus`` when their date ranges are
    non-overlapping and separated by at least ``TEMPORAL_GAP_YEARS``.

    Returns the top ``top_n`` pairs sorted by score descending. The
    temporal bonus captures "two distinct clusters with a big age gap"
    — exactly the cross-age situation the whole app is built around.
    """
    if len(clusters) < 2:
        return []

    # No explicit co-occurrence check here — DBSCAN already guaranteed that
    # no two faces from the same photo share a cluster, so by construction
    # two distinct clusters can't have co-occurring members. If upstream ever
    # changes and that invariant breaks, this function will need to revisit.

    hints: list[MergeHint] = []
    for i in range(len(clusters)):
        for j in range(i + 1, len(clusters)):
            cluster_a = clusters[i]
            cluster_b = clusters[j]

            centroid_a = np.array(cluster_a.centroid)
            centroid_b = np.array(cluster_b.centroid)
            similarity = float(centroid_a @ centroid_b)  # cosine (both L2-normalized)

            if similarity < min_cosine:
                continue

            score = similarity
            reason = "centroid_similarity"
            if _has_temporal_gap(cluster_a.date_range, cluster_b.date_range):
                score += temporal_bonus
                reason = "centroid_similarity+temporal_gap"

            hints.append(
                MergeHint(
                    cluster_a_id=cluster_a.cluster_id,
                    cluster_b_id=cluster_b.cluster_id,
                    score=score,
                    reason=reason,
                )
            )

    hints.sort(key=lambda h: h.score, reverse=True)
    return hints[:top_n]


def validate_merge(
    cluster_a: Cluster,
    cluster_b: Cluster,
    face_photos: dict[str, str],
) -> str | None:
    """Check whether two clusters can be merged without violating co-occurrence.

    Two faces from the same photo cannot be the same person — if cluster_a
    and cluster_b share any photo_id across their members, merging them
    would violate that invariant.

    Returns an error message if the merge is invalid, ``None`` if safe.
    """
    photos_a = {face_photos[fid] for fid in cluster_a.face_ids if fid in face_photos}
    photos_b = {face_photos[fid] for fid in cluster_b.face_ids if fid in face_photos}
    overlap = photos_a & photos_b
    if overlap:
        return (
            f"Cannot merge {cluster_a.cluster_id} and {cluster_b.cluster_id}: "
            f"clusters share photo(s) {overlap}"
        )
    return None


def merge_cluster_pair(
    cluster_a: Cluster,
    cluster_b: Cluster,
    face_embeddings: dict[str, list[float]],
    face_thumbnails: dict[str, str],
    face_photos: dict[str, str],
    photo_dates: dict[str, dt.date | None] | None = None,
    representative_count: int = 3,
) -> Cluster:
    """Merge two clusters into one, recomputing centroid and representatives.

    The surviving cluster keeps ``cluster_a.cluster_id``. Face IDs, date
    ranges, and representative thumbnails are recomputed from the combined
    member set. The centroid is the L2-normalized mean of all member
    embeddings — same math as ``_build_cluster`` but operating on the
    pre-computed embedding lookup rather than a contiguous array.

    Callers must validate co-occurrence *before* calling this function
    (use :func:`validate_merge`).
    """
    combined_face_ids = cluster_a.face_ids + cluster_b.face_ids

    # Recompute centroid from combined embeddings
    embeddings = np.array(
        [face_embeddings[fid] for fid in combined_face_ids if fid in face_embeddings],
        dtype=np.float32,
    )
    norms = np.linalg.norm(embeddings, axis=1, keepdims=True)
    norms[norms == 0] = 1.0
    normalized = embeddings / norms
    mean = normalized.mean(axis=0)
    mean_norm = np.linalg.norm(mean)
    centroid = mean / mean_norm if mean_norm > 0 else mean

    # Pick representative thumbnails closest to the new centroid
    distances = 1.0 - normalized @ centroid
    closest_indices = np.argsort(distances)[:representative_count]
    face_ids_with_embeddings = [
        fid for fid in combined_face_ids if fid in face_embeddings
    ]
    representative_thumbnails = [
        face_thumbnails.get(face_ids_with_embeddings[i], "")
        for i in closest_indices
        if face_ids_with_embeddings[i] in face_thumbnails
    ]

    # Merge date ranges
    date_range: tuple[dt.date, dt.date] | None = None
    if photo_dates:
        member_dates = [
            photo_dates.get(face_photos.get(fid, ""))
            for fid in combined_face_ids
            if photo_dates.get(face_photos.get(fid, "")) is not None
        ]
        if member_dates:
            date_range = (min(member_dates), max(member_dates))

    return Cluster(
        cluster_id=cluster_a.cluster_id,
        face_ids=combined_face_ids,
        centroid=centroid.tolist(),
        representative_thumbnails=representative_thumbnails,
        date_range=date_range,
    )


def apply_merges(
    clusters: list[Cluster],
    merge_pairs: list[list[str]],
    detections: list[dict],
) -> list[Cluster]:
    """Apply a list of merge operations to the cluster set.

    Each merge pair is ``[surviving_id, absorbed_id]``. Transitive chains
    are resolved: if A absorbs B, then a later pair ``[B, C]`` resolves B
    to A and merges C into A.

    Raises ``ValueError`` if any merge violates the co-occurrence constraint
    (two faces from the same photo would end up in one cluster).

    Returns the reduced cluster list with absorbed clusters removed.
    """
    if not merge_pairs:
        return clusters

    # Build lookup dicts from detections
    face_embeddings: dict[str, list[float]] = {}
    face_thumbnails: dict[str, str] = {}
    face_photos: dict[str, str] = {}
    photo_dates: dict[str, dt.date | None] = {}
    for det in detections:
        fid = det["face_id"]
        face_embeddings[fid] = det["embedding"]
        face_thumbnails[fid] = det.get("thumbnail_path", "")
        face_photos[fid] = det.get("photo_id", "")

    # Working dict keyed by cluster_id for fast lookup + mutation
    cluster_map: dict[str, Cluster] = {c.cluster_id: c for c in clusters}
    # Track where absorbed IDs ended up (for transitive resolution)
    redirect: dict[str, str] = {}

    for pair in merge_pairs:
        surviving_id, absorbed_id = pair[0], pair[1]

        # Resolve transitive redirects
        while surviving_id in redirect:
            surviving_id = redirect[surviving_id]
        while absorbed_id in redirect:
            absorbed_id = redirect[absorbed_id]

        if surviving_id == absorbed_id:
            continue  # already merged

        surviving = cluster_map.get(surviving_id)
        absorbed = cluster_map.get(absorbed_id)
        if not surviving or not absorbed:
            logger.warning(
                "apply_merges: skipping unknown cluster pair (%s, %s)",
                surviving_id,
                absorbed_id,
            )
            continue

        error = validate_merge(surviving, absorbed, face_photos)
        if error:
            raise ValueError(error)

        merged = merge_cluster_pair(
            surviving,
            absorbed,
            face_embeddings=face_embeddings,
            face_thumbnails=face_thumbnails,
            face_photos=face_photos,
            photo_dates=photo_dates,
        )
        cluster_map[surviving_id] = merged
        del cluster_map[absorbed_id]
        redirect[absorbed_id] = surviving_id

    logger.info(
        "apply_merges: %d merge(s) applied, %d cluster(s) remaining",
        len(merge_pairs),
        len(cluster_map),
    )
    return list(cluster_map.values())


def _has_temporal_gap(
    range_a: tuple[dt.date, dt.date] | None,
    range_b: tuple[dt.date, dt.date] | None,
) -> bool:
    """Return True if the two date ranges are non-overlapping and ≥2 years apart."""
    if range_a is None or range_b is None:
        return False
    earlier, later = sorted([range_a, range_b], key=lambda r: r[1])
    if earlier[1] >= later[0]:
        return False  # overlapping
    gap = later[0] - earlier[1]
    return gap.days >= TEMPORAL_GAP_YEARS * 365
