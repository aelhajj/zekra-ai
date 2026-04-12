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

from dataclasses import asdict
from pathlib import Path
from typing import TypedDict

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.graph.state import CompiledStateGraph

from backend.errors import DuplicateNodeError
from backend.graph.store import GraphStore
from backend.llm.checkpointer import get_checkpointer
from backend.logging import logger
from backend.models.graph import FaceDetection, Photo
from backend.vision.embedder import FaceEmbedder
from backend.vision.exif import extract_metadata
from backend.vision.search import search_by_vector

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


# --- Graph factory ---


def build_ingest_graph(
    store: GraphStore,
    embedder: FaceEmbedder,
    thumbnails_root: Path,
    checkpointer: BaseCheckpointSaver | None = None,
) -> CompiledStateGraph:
    """Build and compile the ingest graph with closed-over dependencies.

    Currently wires ``START → ingest → detect → match → END``. Subsequent
    nodes (``auto_assign``, ``group``, ``suggest``, ``await_review``,
    ``apply_labels``, ``discard_unlabeled``) are added to the builder as
    each lands — never as stubs.

    ``checkpointer`` is optional: when ``None`` (production default), the
    module-level ``get_checkpointer()`` is used. Tests pass an
    ``InMemorySaver`` so they don't touch ``packs/checkpoints.sqlite``.
    """
    builder = StateGraph(IngestState)

    builder.add_node("ingest", _make_ingest_node(store))
    builder.add_node("detect", _make_detect_node(store, embedder, thumbnails_root))
    builder.add_node("match", _make_match_node(store))

    builder.add_edge(START, "ingest")
    builder.add_edge("ingest", "detect")
    builder.add_edge("detect", "match")
    builder.add_edge("match", END)

    return builder.compile(checkpointer=checkpointer or get_checkpointer())
