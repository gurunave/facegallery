"""Face detection and embedding."""
import threading
from dataclasses import dataclass
from typing import Protocol

import numpy as np


@dataclass
class DetectedFace:
    bbox: tuple[float, float, float, float]  # x1, y1, x2, y2 in image pixels
    score: float
    embedding: np.ndarray  # L2-normalised float32 vector


class FaceEngine(Protocol):
    def detect(self, image_bgr: np.ndarray) -> list[DetectedFace]: ...


class InsightFaceEngine:
    """InsightFace (SCRFD detector + ArcFace embeddings), loaded on first use.

    The model pack (~280 MB) is downloaded to ~/.insightface the first time.
    """

    def __init__(self, model_name: str = "buffalo_l", det_size: int = 640):
        self._model_name = model_name
        self._det_size = det_size
        self._app = None
        self._lock = threading.Lock()

    def _load(self):
        with self._lock:
            if self._app is None:
                from insightface.app import FaceAnalysis

                app = FaceAnalysis(
                    name=self._model_name,
                    allowed_modules=["detection", "recognition"],
                    providers=["CPUExecutionProvider"],
                )
                app.prepare(ctx_id=-1, det_size=(self._det_size, self._det_size))
                self._app = app
        return self._app

    def detect(self, image_bgr: np.ndarray) -> list[DetectedFace]:
        faces = self._load().get(image_bgr)
        return [
            DetectedFace(
                bbox=tuple(float(v) for v in f.bbox),
                score=float(f.det_score),
                embedding=np.asarray(f.normed_embedding, dtype=np.float32),
            )
            for f in faces
        ]
