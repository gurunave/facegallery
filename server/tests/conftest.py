import io

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.config import Settings
from app.faces import DetectedFace
from app.main import create_app

DIM = 512


def identity(seed: int) -> np.ndarray:
    v = np.random.default_rng(seed).standard_normal(DIM).astype(np.float32)
    return v / np.linalg.norm(v)


def variant(base: np.ndarray, seed: int, noise: float = 0.3) -> np.ndarray:
    """Another photo of the same person: the base embedding plus some noise."""
    v = base + noise * np.random.default_rng(seed).standard_normal(DIM).astype(np.float32) / np.sqrt(DIM)
    return v / np.linalg.norm(v)


class FakeEngine:
    """Looks up faces by the colour of the image's top-left pixel."""

    def __init__(self):
        self.by_colour: dict[tuple[int, int, int], list[DetectedFace]] = {}

    def register(self, colour, embeddings, score=0.9):
        self.by_colour[colour] = [
            DetectedFace(bbox=(10.0 + 40 * i, 10.0, 40.0 + 40 * i, 40.0), score=score, embedding=e)
            for i, e in enumerate(embeddings)
        ]

    def detect(self, image_bgr):
        b, g, r = (int(x) for x in image_bgr[0, 0])
        return self.by_colour.get((r, g, b), [])


def make_jpeg(colour) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (200, 100), colour).save(buf, "PNG")  # PNG keeps the exact colour
    return buf.getvalue()


@pytest.fixture
def engine():
    return FakeEngine()


@pytest.fixture
def client(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, match_threshold=0.5), engine=engine)
    with TestClient(app) as c:
        yield c


def upload(client, colour, name="photo.png"):
    return client.post("/photos", files={"file": (name, make_jpeg(colour), "image/png")})
