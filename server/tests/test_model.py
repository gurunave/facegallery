"""End-to-end check with the real InsightFace model (downloads ~280 MB on first run).

Run with:  RUN_MODEL_TESTS=1 pytest tests/test_model.py
"""
import io
import os
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from PIL import Image, ImageOps

from app.config import Settings
from app.main import create_app

pytestmark = pytest.mark.skipif(os.getenv("RUN_MODEL_TESTS") != "1", reason="set RUN_MODEL_TESTS=1")

insightface = pytest.importorskip("insightface")
IMAGES = Path(insightface.__file__).parent / "data" / "images"


def _bytes(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=92)
    return buf.getvalue()


@pytest.fixture(scope="module")
def client(tmp_path_factory):
    app = create_app(Settings(data_dir=tmp_path_factory.mktemp("data")))
    with TestClient(app) as c:
        yield c


def _upload(client, img, name):
    r = client.post("/photos", files={"file": (name, _bytes(img), "image/jpeg")})
    assert r.status_code == 201, r.text
    return r.json()


def test_group_photo_and_crop_of_one_person(client):
    group = Image.open(IMAGES / "t1.jpg").convert("RGB")
    p_group = _upload(client, group, "group.jpg")
    assert len(p_group["faces"]) == 6
    assert len({f["person_id"] for f in p_group["faces"]}) == 6

    # A tighter, smaller shot of one person from the group: should join that person.
    target = p_group["faces"][2]
    x1, y1, x2, y2 = target["bbox"]
    w, h = x2 - x1, y2 - y1
    crop = group.crop((int(x1 - w), int(y1 - h), int(x2 + w), int(y2 + h))).resize((300, 360))
    p_crop = _upload(client, crop, "crop.jpg")
    assert [f["person_id"] for f in p_crop["faces"]] == [target["person_id"]]


def _in_scene(face: Image.Image, size=(480, 640), at=(150, 200), scale=2) -> Image.Image:
    """The sample is a tight 112x112 face crop; place it in a bigger frame like a real photo."""
    scene = Image.new("RGB", size, (120, 140, 160))
    scene.paste(face.resize((face.width * scale, face.height * scale)), at)
    return scene


def test_mirrored_photo_joins_same_person(client):
    hanks = _in_scene(Image.open(IMAGES / "Tom_Hanks_54745.png").convert("RGB"))
    first = _upload(client, hanks, "hanks.jpg")
    second = _upload(client, ImageOps.mirror(hanks), "hanks-mirror.jpg")
    assert len(first["faces"]) == 1 and len(second["faces"]) == 1
    assert first["faces"][0]["person_id"] == second["faces"][0]["person_id"]

    person = client.get(f"/persons/{first['faces'][0]['person_id']}").json()
    assert person["photo_count"] == 2
    # Nobody from the group photo was merged into this person.
    assert len(client.get("/persons").json()) == 7
