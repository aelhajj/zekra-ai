"""LangGraph photo ingestion pipeline.

One graph, one state per run. A caregiver uploads a batch of 1..N photos
via ``POST /api/v1/ingest``; the graph walks them through face detection
and (in future layers) matching, clustering, caregiver review via
``interrupt()``, and label persistence.

Each ``POST /ingest`` is one LangGraph thread. State is checkpointed
between nodes, so a caregiver can walk away mid-review and resume the
same thread later with ``Command(resume=...)``.

State serialization gotcha:
    ``IngestState`` is a ``TypedDict`` of JSON-compatible primitives,
    not dataclass/Pydantic instances. LangGraph's msgpack serializer
    warns on unregistered types and silently coerces ``tuple`` →
    ``list`` on reload. Nodes hydrate to domain objects on entry
    (``DetectedFace(**d)``) and dehydrate before returning
    (``asdict(d)``).
"""

import datetime as dt
import uuid
from dataclasses import asdict
from pathlib import Path
from typing import TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.types import interrupt

from backend.errors import DuplicateNodeError
from backend.graph.store import GraphStore
from backend.llm.checkpointer import get_checkpointer
from backend.logging import logger
from backend.models.graph import FaceDetection, Person, Photo
from backend.vision.clustering import (
    Cluster,
    apply_merges,
    dbscan_with_co_occurrence,
    propose_merges,
)
from backend.vision.embedder import DetectedFace, FaceEmbedder
from backend.vision.exif import extract_metadata
from backend.vision.search import AUTO_ASSIGN_HIGH, search_by_vector

# --- State shape ---


class IngestState(TypedDict, total=False):
    """LangGraph state for one ingest run.

    Values are JSON-compatible primitives (``dict``, ``list``, ``str``,
    ``int``, ``float``, ``bool``, ``None``). Domain objects like
    ``DetectedFace`` are hydrated inside nodes from their serialized
    dict form and dehydrated before being written back to state.

    Fields are added to this TypedDict as the nodes that produce them
    land — ``total=False`` means every field is optional, so a state
    snapshot from an early node is a valid ``IngestState``.
    """

    #: Input from the API: ``[{"path": "/data/photos/...jpg", "label": "Eid 2023"}, ...]``
    photos_in: list[dict]
    #: Set by ``ingest``: IDs of the ``Photo`` nodes created in Kuzu for this run.
    photo_ids: list[str]
    #: Set by ``detect``: one serialized ``DetectedFace`` per face found across all photos.
    detections: list[dict]
    #: Set by ``match``: per-``face_id`` top-k ``FaceCandidate`` dicts, ordered by score desc.
    #: Faces with zero candidates still get an entry (empty list) so downstream nodes can
    #: tell "processed, no match" apart from "not processed yet".
    matches: dict[str, list[dict]]
    #: Set by ``auto_assign``: ``face_id``s whose top match exceeded ``AUTO_ASSIGN_HIGH`` and
    #: were written to the KG as ``OF_PERSON`` edges without caregiver review.
    auto_assigned: list[str]
    #: Set by ``group``: one serialized ``Cluster`` per DBSCAN-derived group of
    #: pending (non-auto-assigned) detections. Cluster members come strictly from
    #: the current run — clustering is ephemeral state, never persisted to the KG.
    clusters: list[dict]
    #: Set by ``suggest``: cluster-pair merge hints, ordered by score desc.
    merge_hints: list[dict]
    #: Set by ``await_review`` on resume: cluster merge pairs from the caregiver.
    #: Each pair is ``[surviving_id, absorbed_id]``. Applied before labels are
    #: processed — the merged cluster list is written back to ``clusters``.
    merges: list[list[str]]
    #: Set by ``await_review`` on resume: caregiver-supplied labels from
    #: ``Command(resume=...)``.  Shape: ``{cluster_id: person_id | "new" | "skip", ...}``.
    #: ``"new"`` means "create a new Person for this cluster"; ``"skip"`` means
    #: "discard these faces".  Merge-hint acceptances are expressed by giving
    #: two clusters the same ``person_id`` (or both ``"new"``).
    labels: dict[str, str]


# --- Nodes (closures built by ``build_ingest_graph`` so deps are injected) ---


def _make_ingest_node(store: GraphStore):
    """Build the ``ingest`` node: create ``Photo`` nodes in Kuzu from ``photos_in``.

    The caller is expected to have already written image bytes to disk;
    this node only creates the Kuzu records and records their IDs in
    state. EXIF/``date_taken`` is deferred to the ``detect`` node because
    the detect node has to open each image anyway — no point opening
    twice.
    """

    def ingest_node(state: IngestState) -> dict:
        photos_in = state.get("photos_in", [])
        photo_ids: list[str] = []
        for entry in photos_in:
            file_path = entry["path"]
            label = entry.get("label", "")
            photo_id = f"ph_{Path(file_path).stem}"
            photo = Photo(id=photo_id, file_path=file_path, label=label)
            try:
                store.create_node("Photo", photo)
            except DuplicateNodeError:
                # Resume safety: Photo already exists from a prior crashed
                # run. LangGraph checkpoints normally prevent re-execution,
                # but a mid-ingest crash can leave the node behind.
                logger.debug("Photo %s already exists, skipping create", photo_id)
            photo_ids.append(photo_id)

        logger.info("ingest node: created %d Photo node(s)", len(photo_ids))
        return {"photo_ids": photo_ids}

    return ingest_node


def _make_detect_node(
    store: GraphStore,
    embedder: FaceEmbedder,
    thumbnails_root: Path,
):
    """Build the ``detect`` node: EXIF → detect all faces → persist ``FaceDetection``s.

    For each ``Photo`` created by ``ingest``:

    1. Extract EXIF ``date_taken`` (best effort) and ``SET`` it on the Photo.
    2. Run :meth:`FaceEmbedder.detect_all` — one ``DetectedFace`` per face
       plus a thumbnail on disk.
    3. Persist each face as a ``FaceDetection`` node with a ``HAS_FACE``
       edge to the Photo.
    4. If a photo has zero faces, ``DETACH DELETE`` the Photo and
       ``unlink`` its file — it contributed nothing and a zero-face
       ``Photo`` just pollutes the KG.

    Returns the detected faces in ``state["detections"]`` as dehydrated
    dicts; downstream nodes rehydrate via ``DetectedFace(**d)``.
    """

    def detect_node(state: IngestState) -> dict:
        photos_in = state.get("photos_in", [])
        photo_ids = state.get("photo_ids", [])
        detections: list[dict] = []

        for entry, photo_id in zip(photos_in, photo_ids, strict=True):
            file_path = entry["path"]

            # Best-effort EXIF capture date — SET on the Photo if present,
            # left NULL for screenshots / re-exports / anything stripped.
            date_taken = extract_metadata(file_path).get("date_taken")
            if date_taken is not None:
                store.execute(
                    "MATCH (p:Photo {id: $id}) SET p.date_taken = $date",
                    {"id": photo_id, "date": date_taken.isoformat()},
                )

            detected_faces = embedder.detect_all(
                image_path=file_path,
                photo_id=photo_id,
                thumbnail_dir=thumbnails_root,
            )

            if not detected_faces:
                # Empty photo — remove from KG and disk. Better a clean
                # KG than a graveyard of face-less uploads.
                store.execute(
                    "MATCH (p:Photo {id: $id}) DETACH DELETE p",
                    {"id": photo_id},
                )
                Path(file_path).unlink(missing_ok=True)
                logger.info("detect node: discarded %s (0 faces)", photo_id)
                continue

            for face in detected_faces:
                face_model = FaceDetection(
                    id=face.face_id,
                    photo_id=face.photo_id,
                    detection_score=face.detection_score,
                    thumbnail_path=face.thumbnail_path,
                )
                store.create_node(
                    "FaceDetection",
                    face_model,
                    drop_fields=["photo_id"],  # photo_id becomes a HAS_FACE edge
                    extra={
                        "embedding": face.embedding,
                        "bounding_box": face.bounding_box,
                    },
                )
                store.connect(
                    rel_type="HAS_FACE",
                    source_table="Photo",
                    source_id=photo_id,
                    target_table="FaceDetection",
                    target_id=face.face_id,
                )
                detections.append(asdict(face))

        logger.info(
            "detect node: %d face(s) across %d photo(s)",
            len(detections),
            len(photo_ids),
        )
        return {"detections": detections}

    return detect_node


def _make_match_node(store: GraphStore):
    """Build the ``match`` node: query the labeled KG for each detected face.

    For every ``DetectedFace`` in ``state["detections"]``, run the HNSW
    vector search against labeled ``FaceDetection`` nodes (i.e. ones that
    already have an ``OF_PERSON`` edge) and keep the top-k candidates.
    Faces with zero candidates still get a key in the output dict — an
    empty list — so ``auto_assign`` and ``await_review`` downstream can
    distinguish "processed, no match" from "not processed yet".

    Read-only node: no KG mutations, no file I/O. State in, state out.
    """

    def match_node(state: IngestState) -> dict:
        detections = state.get("detections", [])
        matches: dict[str, list[dict]] = {}

        for detection in detections:
            face_id = detection["face_id"]
            candidates = search_by_vector(
                store,
                query_vec=detection["embedding"],
                top_k=3,
                labeled_only=True,
            )
            matches[face_id] = [asdict(candidate) for candidate in candidates]

        total_candidates = sum(len(cs) for cs in matches.values())
        logger.info(
            "match node: %d face(s) → %d total candidate(s)",
            len(matches),
            total_candidates,
        )
        return {"matches": matches}

    return match_node


def _fetch_photo_dates(store: GraphStore, photo_ids: set[str]) -> dict[str, dt.date | None]:
    """Load ``date_taken`` for a set of Photo ids, parsing ISO strings to ``date``.

    Kuzu stores ``date_taken`` as a ``STRING`` column (ISO format) per the schema's
    type map. Empty strings come back as ``None`` via ``GraphStore.query``'s
    ``"" → None`` normalization. Non-empty strings are parsed with
    ``date.fromisoformat``; parse failures are logged and treated as ``None`` so
    a single bad EXIF date never blocks an ingest run.

    Used by the ``group`` node to populate each cluster's ``date_range``, which
    the downstream ``suggest`` node uses as a cross-age merge-hint signal.
    """
    dates: dict[str, dt.date | None] = {}
    for photo_id in photo_ids:
        rows = store.query(
            "MATCH (p:Photo {id: $id}) RETURN p.date_taken",
            params={"id": photo_id},
        )
        if not rows:
            dates[photo_id] = None
            continue
        raw = rows[0]["date_taken"]
        if not raw:
            dates[photo_id] = None
            continue
        try:
            dates[photo_id] = dt.date.fromisoformat(raw)
        except ValueError:
            logger.warning("group node: unparseable date_taken %r for %s", raw, photo_id)
            dates[photo_id] = None
    return dates


def _make_auto_assign_node(store: GraphStore):
    """Build the ``auto_assign`` node: promote top matches above ``AUTO_ASSIGN_HIGH``.

    For every face whose top candidate's score clears ``AUTO_ASSIGN_HIGH``
    (0.75, tighter than the patient ``/identify`` path's ``CONFIDENCE_HIGH``
    — see backend/vision/search.py), write an ``OF_PERSON`` edge from the
    query ``FaceDetection`` to the matched ``Person`` and record the
    face_id in ``state["auto_assigned"]``. Faces that don't clear the bar
    are left untouched for the downstream clustering + caregiver review
    path — the ``group`` node filters ``detections − auto_assigned``.

    Uses ``MERGE`` so the write is idempotent: if LangGraph replays this
    node after a mid-node crash, already-created edges are preserved and
    no duplicates are written.
    """

    def auto_assign_node(state: IngestState) -> dict:
        matches = state.get("matches", {})
        auto_assigned: list[str] = []

        for face_id, candidates in matches.items():
            if not candidates:
                continue
            top = candidates[0]
            if top["score"] < AUTO_ASSIGN_HIGH:
                continue

            store.execute(
                "MATCH (fd:FaceDetection {id: $face_id}), (p:Person {id: $person_id}) "
                "MERGE (fd)-[:OF_PERSON]->(p)",
                {"face_id": face_id, "person_id": top["person_id"]},
            )
            auto_assigned.append(face_id)

        logger.info(
            "auto_assign node: promoted %d/%d face(s) above threshold %.2f",
            len(auto_assigned),
            len(matches),
            AUTO_ASSIGN_HIGH,
        )
        return {"auto_assigned": auto_assigned}

    return auto_assign_node


def _make_group_node(store: GraphStore):
    """Build the ``group`` node: cluster non-auto-assigned faces via DBSCAN.

    Filters ``detections − auto_assigned`` to get the "pending" set (faces
    that need caregiver review), hydrates each back into a ``DetectedFace``,
    fetches ``date_taken`` for their parent Photos (used by ``suggest`` for
    cross-age merge hints), then hands everything to
    :func:`dbscan_with_co_occurrence`. The resulting ``Cluster`` objects are
    dehydrated via Pydantic's ``model_dump(mode="json")`` so ``date_range``
    (a ``tuple[date, date]``) round-trips through LangGraph's msgpack
    state serializer cleanly.

    Almost pure compute — touches Kuzu only for the photo-dates lookup, no
    writes. When zero faces are pending (every detection was auto-assigned
    or the batch had zero faces), writes ``clusters=[]`` and lets the
    ``suggest`` node's router skip the interrupt entirely.

    Clustering is ephemeral graph state: the resulting ``Cluster`` objects
    live only in ``IngestState`` and never become KG entities. They either
    get labeled (``apply_labels`` writes ``OF_PERSON`` edges) or discarded
    (``discard_unlabeled`` deletes the member ``FaceDetection``s).
    """

    def group_node(state: IngestState) -> dict:
        detections_raw = state.get("detections", [])
        auto_assigned = set(state.get("auto_assigned", []))

        pending = [
            DetectedFace(**detection)
            for detection in detections_raw
            if detection["face_id"] not in auto_assigned
        ]

        if not pending:
            logger.info("group node: no pending faces, skipping clustering")
            return {"clusters": []}

        photo_dates = _fetch_photo_dates(
            store, {detection.photo_id for detection in pending}
        )

        clusters = dbscan_with_co_occurrence(
            detections=pending,
            photo_dates=photo_dates,
        )

        logger.info(
            "group node: %d pending face(s) → %d cluster(s)", len(pending), len(clusters)
        )
        return {"clusters": [cluster.model_dump(mode="json") for cluster in clusters]}

    return group_node


def _make_suggest_node():
    """Build the ``suggest`` node: propose cluster merges for caregiver review.

    Hydrates ``state["clusters"]`` back into ``Cluster`` objects and calls
    :func:`propose_merges`, which scores every unordered cluster pair by
    centroid cosine similarity plus a temporal-gap bonus (two clusters with
    non-overlapping date ranges ≥2 years apart get a boost — exactly the
    cross-age situation the app is built around).

    Pure compute — no KG, no disk, no external calls. Everything it needs
    is already materialized in the clusters from the ``group`` node.

    The output ``merge_hints`` are presented to the caregiver alongside
    the cluster cards in ``await_review``: "do cluster A and cluster B
    look like the same person at different life stages?"
    """

    def suggest_node(state: IngestState) -> dict:
        clusters_raw = state.get("clusters", [])
        if not clusters_raw:
            return {"merge_hints": []}

        clusters = [Cluster.model_validate(c) for c in clusters_raw]
        hints = propose_merges(clusters)

        logger.info(
            "suggest node: %d cluster(s) → %d merge hint(s)", len(clusters), len(hints)
        )
        return {"merge_hints": [hint.model_dump(mode="json") for hint in hints]}

    return suggest_node


def _route_after_suggest(state: IngestState) -> str:
    """Conditional edge: skip ``await_review`` when there's nothing to review.

    If every detection was auto-assigned (or the batch had zero faces),
    ``group`` writes ``clusters=[]`` and there's no point interrupting the
    caregiver. Route straight to ``END``.
    """
    if state.get("clusters"):
        return "await_review"
    return END


def _make_await_review_node():
    """Build the ``await_review`` node: pause for caregiver labels.

    Assembles a review payload from ``clusters``, ``merge_hints``, and the
    per-cluster best match candidates (pulled from ``matches``), then calls
    ``interrupt()`` to park the graph. The caregiver UI renders cluster
    cards with representative thumbnails, match candidates, and merge-hint
    suggestions; the caregiver responds with a label dict.

    On resume (``Command(resume={"merges": [...], "labels": {...}})``),
    ``interrupt()`` returns the review dict. If ``merges`` is non-empty,
    the cluster list is rewritten via :func:`apply_merges` before labels
    are stored. Downstream nodes see the post-merge cluster list.

    **Idempotency:** This node has no side effects before ``interrupt()``,
    so a re-run on resume is harmless — the payload is rebuilt identically
    and ``interrupt()`` returns the resume value immediately.
    """

    def await_review_node(state: IngestState) -> dict:
        clusters_raw = state.get("clusters", [])
        merge_hints_raw = state.get("merge_hints", [])
        matches = state.get("matches", {})
        detections_raw = state.get("detections", [])

        # Build per-cluster match summaries so the caregiver sees "best
        # guess" alongside the face thumbnails. Each cluster's members may
        # have different top-k candidates; collect unique person_ids with
        # their best score across the cluster.
        cluster_candidates: dict[str, list[dict]] = {}
        for cluster in clusters_raw:
            seen: dict[str, dict] = {}  # person_id → best candidate dict
            for face_id in cluster["face_ids"]:
                for candidate in matches.get(face_id, []):
                    pid = candidate["person_id"]
                    if pid not in seen or candidate["score"] > seen[pid]["score"]:
                        seen[pid] = candidate
            cluster_candidates[cluster["cluster_id"]] = sorted(
                seen.values(), key=lambda c: c["score"], reverse=True
            )

        review_payload = {
            "clusters": clusters_raw,
            "merge_hints": merge_hints_raw,
            "cluster_candidates": cluster_candidates,
        }

        resume_value = interrupt(review_payload)
        merge_pairs: list[list[str]] = resume_value.get("merges", [])
        labels: dict[str, str] = resume_value["labels"]

        # Apply cluster merges before writing state
        result: dict = {"labels": labels, "merges": merge_pairs}
        if merge_pairs:
            clusters = [Cluster.model_validate(c) for c in clusters_raw]
            merged_clusters = apply_merges(clusters, merge_pairs, detections_raw)
            result["clusters"] = [
                c.model_dump(mode="json") for c in merged_clusters
            ]
            logger.info(
                "await_review node: applied %d merge(s), %d → %d cluster(s)",
                len(merge_pairs),
                len(clusters_raw),
                len(merged_clusters),
            )

        logger.info("await_review node: received labels for %d cluster(s)", len(labels))
        return result

    return await_review_node


def _make_apply_labels_node(store: GraphStore):
    """Build the ``apply_labels`` node: write ``OF_PERSON`` edges for labeled clusters.

    Reads ``state["labels"]`` (set by ``await_review`` on resume) and
    ``state["clusters"]`` to map each cluster to its member face_ids.

    Label values:

    - **existing person_id** (e.g. ``"p_ahmed"``) — ``MERGE`` an
      ``OF_PERSON`` edge from each member ``FaceDetection`` to that
      ``Person``.
    - **``"new:<Name>"``** — create a fresh ``Person`` node with a
      generated ID and the given name, then link the faces.
    - **``"skip"``** — ignored here; handled by ``discard_unlabeled``.

    All ``OF_PERSON`` writes use ``MERGE`` so the node is idempotent: a
    LangGraph replay after a mid-node crash won't produce duplicate edges.
    """

    def apply_labels_node(state: IngestState) -> dict:
        labels = state.get("labels", {})
        clusters_raw = state.get("clusters", [])

        cluster_faces: dict[str, list[str]] = {
            c["cluster_id"]: c["face_ids"] for c in clusters_raw
        }

        applied = 0
        for cluster_id, label in labels.items():
            if label == "skip":
                continue

            face_ids = cluster_faces.get(cluster_id, [])
            if not face_ids:
                logger.warning(
                    "apply_labels: cluster %s not found in state", cluster_id
                )
                continue

            if label.startswith("new:"):
                person_name = label[4:].strip()
                person_id = f"p_{uuid.uuid4().hex[:8]}"
                store.create_node(
                    "Person",
                    Person(id=person_id, name=person_name, relationship="unknown"),
                )
                logger.info(
                    "apply_labels: created Person %s (%s)", person_id, person_name
                )
            else:
                person_id = label

            for face_id in face_ids:
                store.execute(
                    "MATCH (fd:FaceDetection {id: $face_id}), (p:Person {id: $person_id}) "
                    "MERGE (fd)-[:OF_PERSON]->(p)",
                    {"face_id": face_id, "person_id": person_id},
                )
            applied += len(face_ids)

        logger.info("apply_labels: linked %d face(s) to persons", applied)
        return {}

    return apply_labels_node


def _make_discard_unlabeled_node(store: GraphStore):
    """Build the ``discard_unlabeled`` node: delete skipped faces and empty photos.

    Clusters labeled ``"skip"`` (or absent from ``labels`` entirely — the
    caregiver didn't bother labeling them) have their member
    ``FaceDetection`` nodes ``DETACH DELETE``d from the KG and their
    thumbnail files removed from disk.

    After deletion, any ``Photo`` from this run that no longer has
    ``HAS_FACE`` edges is pruned (``DETACH DELETE`` + ``unlink``).

    All noise points were promoted to singleton clusters by
    :func:`dbscan_with_co_occurrence`, so every pending face belongs to
    exactly one cluster — no orphans.
    """

    def discard_unlabeled_node(state: IngestState) -> dict:
        labels = state.get("labels", {})
        clusters_raw = state.get("clusters", [])
        detections_raw = state.get("detections", [])
        photo_ids = state.get("photo_ids", [])

        # face_id → thumbnail path for disk cleanup
        thumbnails = {d["face_id"]: d.get("thumbnail_path") for d in detections_raw}

        # Collect faces from clusters labeled "skip" or unlabeled
        discard_face_ids: list[str] = []
        for cluster in clusters_raw:
            if labels.get(cluster["cluster_id"], "skip") == "skip":
                discard_face_ids.extend(cluster["face_ids"])

        for face_id in discard_face_ids:
            store.execute(
                "MATCH (fd:FaceDetection {id: $id}) DETACH DELETE fd",
                {"id": face_id},
            )
            thumbnail = thumbnails.get(face_id)
            if thumbnail:
                Path(thumbnail).unlink(missing_ok=True)

        # Prune photos from this run that lost all faces
        pruned = 0
        for photo_id in photo_ids:
            rows = store.query(
                "MATCH (p:Photo {id: $id}) "
                "OPTIONAL MATCH (p)-[:HAS_FACE]->(f:FaceDetection) "
                "RETURN p.file_path AS file_path, count(f) AS face_count",
                params={"id": photo_id},
            )
            if not rows:
                continue  # already deleted by detect node (zero faces)
            if rows[0]["face_count"] == 0:
                file_path = rows[0].get("file_path")
                store.execute(
                    "MATCH (p:Photo {id: $id}) DETACH DELETE p",
                    {"id": photo_id},
                )
                if file_path:
                    Path(file_path).unlink(missing_ok=True)
                pruned += 1

        logger.info(
            "discard_unlabeled: deleted %d face(s), pruned %d empty photo(s)",
            len(discard_face_ids),
            pruned,
        )
        return {}

    return discard_unlabeled_node


# --- Graph factory ---


def build_ingest_graph(
    store: GraphStore,
    embedder: FaceEmbedder,
    thumbnails_root: Path,
    checkpointer: BaseCheckpointSaver | None = None,
) -> CompiledStateGraph:
    """Build and compile the ingest graph with closed-over dependencies.

    Wires ``START → ingest → detect → match → auto_assign → group →
    suggest → [route] → await_review → apply_labels → discard_unlabeled
    → END``. The conditional edge after ``suggest`` skips straight to
    ``END`` when there are no clusters to review (every face was
    auto-assigned or the batch had zero faces).

    ``checkpointer`` is optional: when ``None`` (production default), the
    module-level ``get_checkpointer()`` is used. Tests pass an
    ``InMemorySaver`` so they don't touch ``packs/checkpoints.sqlite``.
    """
    builder = StateGraph(IngestState)

    builder.add_node("ingest", _make_ingest_node(store))
    builder.add_node("detect", _make_detect_node(store, embedder, thumbnails_root))
    builder.add_node("match", _make_match_node(store))
    builder.add_node("auto_assign", _make_auto_assign_node(store))
    builder.add_node("group", _make_group_node(store))
    builder.add_node("suggest", _make_suggest_node())
    builder.add_node("await_review", _make_await_review_node())
    builder.add_node("apply_labels", _make_apply_labels_node(store))
    builder.add_node("discard_unlabeled", _make_discard_unlabeled_node(store))

    builder.add_edge(START, "ingest")
    builder.add_edge("ingest", "detect")
    builder.add_edge("detect", "match")
    builder.add_edge("match", "auto_assign")
    builder.add_edge("auto_assign", "group")
    builder.add_edge("group", "suggest")
    builder.add_conditional_edges("suggest", _route_after_suggest, ["await_review", END])
    builder.add_edge("await_review", "apply_labels")
    builder.add_edge("apply_labels", "discard_unlabeled")
    builder.add_edge("discard_unlabeled", END)

    return builder.compile(checkpointer=checkpointer or get_checkpointer())
