"""Face embedder client — detect, align, embed via InsightFace ArcFace MobileFaceNet.

Same structure as EmbeddingClient: private backend, clean public interface.

Pipeline: image → SCRFD detection → affine alignment (112x112) → ArcFace embedding (512-dim).
Model: buffalo_sc (~12 MB, cached in ~/.insightface/). Same ONNX weights Flutter uses.

Usage::

    embedder = FaceEmbedder()
    vec = embedder.embed("data/photos/p_123/ph_abc.jpg")    # 512-dim list or None
    vecs = embedder.embed_batch(["path1.jpg", "path2.jpg"]) # {path: vec}
"""

import numpy as np
from PIL import Image

from backend.logging import logger

_app = None


def _get_app():
    global _app
    if _app is None:
        from insightface.app import FaceAnalysis

        _app = FaceAnalysis(name="buffalo_sc", providers=["CPUExecutionProvider"])
        _app.prepare(ctx_id=0, det_size=(640, 640))
        logger.info("InsightFace buffalo_sc loaded")
    return _app


def _load_bgr(image_path: str) -> "np.ndarray | None":
    try:
        import cv2

        img = cv2.imread(image_path)
        if img is None:
            pil = Image.open(image_path).convert("RGB")
            img = np.array(pil)[:, :, ::-1]  # RGB → BGR
        return img
    except Exception as e:
        logger.error("Failed to load image %s: %s", image_path, e)
        return None


def _bbox_area(bbox: "np.ndarray") -> float:
    x1, y1, x2, y2 = bbox
    return max(0.0, x2 - x1) * max(0.0, y2 - y1)


class FaceEmbedder:
    """Face embedding client. Lazy-loads InsightFace on first call."""

    def embed(self, image_path: str) -> list[float] | None:
        """Detect the largest face and return its 512-dim ArcFace embedding.

        Returns None if no face is detected or the image can't be loaded.
        """
        img = _load_bgr(image_path)
        if img is None:
            return None

        faces = _get_app().get(img)
        if not faces:
            logger.warning("No face detected in %s", image_path)
            return None

        face = max(faces, key=lambda f: _bbox_area(f.bbox))
        return face.embedding.tolist()

    def embed_batch(self, image_paths: list[str]) -> dict[str, list[float]]:
        """Embed multiple images. Returns {path: embedding} for paths where a face was found."""
        return {path: vec for path in image_paths if (vec := self.embed(path)) is not None}
