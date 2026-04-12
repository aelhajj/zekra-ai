"""Face embedder client — detect, align, embed via InsightFace ArcFace.

Same structure as EmbeddingClient: private backend, clean public interface.

Pipeline: image → SCRFD detection → affine alignment (112x112) → ArcFace embedding (512-dim).
Model: configurable via ``settings.face_model`` (default: ``buffalo_l``, ResNet100 ~50 MB).
Cached in ``~/.insightface/``.

Two public entry points:

- ``embed`` / ``embed_bytes`` — single-face convenience. Returns the 512-d
  vector of the largest detected face. Used by the patient ``/identify`` path.
- ``detect_all`` — multi-face ingestion. Returns every detected face as a
  ``DetectedFace`` record (score + bounding box + embedding + thumbnail path)
  and writes cropped thumbnails to disk. Used by the ``detect`` node of the
  ingest graph — a single family photo produces many ``DetectedFace`` rows.

Usage::

    embedder = FaceEmbedder()
    vec = embedder.embed("data/photos/p_123/ph_abc.jpg")    # largest face, 512-d or None
    faces = embedder.detect_all(                            # every face as records
        "data/photos/p_123/ph_abc.jpg",
        photo_id="ph_abc",
        thumbnail_dir=Path("data/thumbnails"),
    )
"""

import uuid
from dataclasses import dataclass
from io import BytesIO
from pathlib import Path

import numpy as np
from PIL import Image

from backend.logging import logger


@dataclass(frozen=True)
class DetectedFace:
    """One face detected in a Photo, ready to be persisted as a FaceDetection node.

    Produced by :meth:`FaceEmbedder.detect_all`; consumed by the ``detect``
    node (which writes it to Kuzu with a ``HAS_FACE`` edge) and by
    ``backend/vision/clustering.py`` (which groups unlabeled faces into
    proto-clusters for caregiver review).

    ``bounding_box`` is ``[x1, y1, x2, y2]`` in pixel coordinates on the
    original image, not normalized — matches InsightFace's native output
    and the Kuzu ``FLOAT[4]`` column. Kept as ``list[float]`` (not tuple)
    so ``dataclasses.asdict`` round-trips cleanly through LangGraph's
    JSON/msgpack state serialization.
    """

    face_id: str
    photo_id: str
    detection_score: float
    bounding_box: list[float]
    embedding: list[float]
    thumbnail_path: str


def _load_bgr(image_path: str) -> "np.ndarray | None":
    try:
        import cv2

        img = cv2.imread(image_path)
        if img is None:
            pil = Image.open(image_path).convert("RGB")
            img = np.array(pil)[:, :, ::-1]  # RGB → BGR
        return img
    except (OSError, Image.UnidentifiedImageError, ValueError) as e:
        logger.error("Failed to load image %s: %s", image_path, e)
        return None


def _bbox_area(bbox: "np.ndarray") -> float:
    x1, y1, x2, y2 = bbox
    return max(0.0, x2 - x1) * max(0.0, y2 - y1)


class FaceEmbedder:
    """Face embedding client. Lazy-loads InsightFace on first call.

    Singleton behavior handled by @lru_cache on get_face_embedder() in dependencies.py.
    """

    def __init__(self, model_name: str | None = None) -> None:
        from backend.config import settings

        self._model_name = model_name or settings.face_model
        self._app = None

    def _get_app(self):  # noqa: ANN202 — returns insightface.app.FaceAnalysis (lazy import)
        if self._app is None:
            from insightface.app import FaceAnalysis

            self._app = FaceAnalysis(name=self._model_name, providers=["CPUExecutionProvider"])
            self._app.prepare(ctx_id=0, det_size=(640, 640))
            logger.info("InsightFace %s loaded", self._model_name)
        return self._app

    def embed(self, image_path: str) -> list[float] | None:
        """Detect the largest face and return its 512-dim ArcFace embedding.

        Returns None if no face is detected or the image can't be loaded.
        """
        img = _load_bgr(image_path)
        if img is None:
            return None
        return self._embed_bgr(img, source=image_path)

    def embed_bytes(self, data: bytes) -> list[float] | None:
        """Embed a face from raw image bytes (JPEG/PNG). No temp file needed."""
        try:
            pil = Image.open(BytesIO(data)).convert("RGB")
            img = np.array(pil)[:, :, ::-1]  # RGB → BGR
            return self._embed_bgr(img, source="<bytes>")
        except (OSError, Image.UnidentifiedImageError, ValueError) as e:
            logger.error("Failed to load image from bytes: %s", e)
            return None

    def _embed_bgr(self, img: "np.ndarray", source: str = "") -> list[float] | None:
        """Core embedding logic on a BGR numpy array."""
        faces = self._get_app().get(img)
        if not faces:
            logger.warning("No face detected in %s", source)
            return None

        face = max(faces, key=lambda f: _bbox_area(f.bbox))
        return face.embedding.tolist()

    def embed_batch(self, image_paths: list[str]) -> dict[str, list[float]]:
        """Embed multiple images. Returns {path: embedding} for paths where a face was found."""
        return {path: vec for path in image_paths if (vec := self.embed(path)) is not None}

    def detect_all(
        self,
        image_path: str,
        photo_id: str,
        thumbnail_dir: Path,
    ) -> list[DetectedFace]:
        """Detect every face in an image, write thumbnails, return DetectedFace records.

        Unlike :meth:`embed` (which keeps only the largest face), this returns
        one record per detected face — a single family photo with five people
        in it yields five ``DetectedFace`` records, each with its own face_id
        and thumbnail on disk.

        Thumbnails are JPEGs written to ``thumbnail_dir / {face_id}.jpg``. The
        directory is created if missing. Degenerate bounding boxes (zero or
        negative area after clipping to image bounds) are dropped.

        Returns an empty list if the image can't be loaded or no faces are
        detected — callers (the ``detect`` node) treat this as "delete the
        Photo, it contributed nothing".
        """
        img = _load_bgr(image_path)
        if img is None:
            return []

        insightface_faces = self._get_app().get(img)
        if not insightface_faces:
            logger.warning("No face detected in %s", image_path)
            return []

        thumbnail_dir.mkdir(parents=True, exist_ok=True)
        image_height, image_width = img.shape[:2]
        detected: list[DetectedFace] = []

        for face in insightface_faces:
            bbox_raw = face.bbox
            x1 = max(0, int(bbox_raw[0]))
            y1 = max(0, int(bbox_raw[1]))
            x2 = min(image_width, int(bbox_raw[2]))
            y2 = min(image_height, int(bbox_raw[3]))
            if x2 <= x1 or y2 <= y1:
                continue  # degenerate bbox after clipping

            face_id = f"fd_{uuid.uuid4().hex[:12]}"
            thumbnail_path = thumbnail_dir / f"{face_id}.jpg"

            crop_bgr = img[y1:y2, x1:x2]
            crop_rgb = crop_bgr[:, :, ::-1]  # BGR → RGB for PIL
            Image.fromarray(crop_rgb).save(thumbnail_path, "JPEG", quality=85)

            detected.append(
                DetectedFace(
                    face_id=face_id,
                    photo_id=photo_id,
                    detection_score=float(face.det_score),
                    bounding_box=[
                        float(bbox_raw[0]),
                        float(bbox_raw[1]),
                        float(bbox_raw[2]),
                        float(bbox_raw[3]),
                    ],
                    embedding=face.embedding.tolist(),
                    thumbnail_path=str(thumbnail_path),
                )
            )

        logger.info("Detected %d face(s) in %s", len(detected), image_path)
        return detected
