"""Uploading photos from the web admin page."""

import io

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.config import Settings
from app.main import create_app
from tests.conftest import identity, make_jpeg

PIN = {"X-Admin-Pin": "2468"}
RED = (255, 0, 0)


@pytest.fixture
def pinned(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)
    with TestClient(app) as c:
        yield c


def test_admin_page_has_an_upload_area(pinned):
    page = pinned.get("/admin", headers={"accept": "text/html"}).text
    assert 'id="upload-button"' in page
    assert 'type="file" id="upload-input" accept="image/*" multiple' in page


def test_upload_goes_to_the_chosen_event(pinned, engine):
    engine.register(RED, [identity(1)])
    second = pinned.post("/events", json={"name": "Second"}, headers=PIN).json()
    first_id = next(e["id"] for e in pinned.get("/events", headers=PIN).json() if e["id"] != second["id"])
    r = pinned.post(
        f"/photos?event={first_id}", files={"file": ("a.png", make_jpeg(RED), "image/png")}, headers=PIN
    )
    assert r.status_code == 201
    assert r.json()["event_id"] == first_id


def test_upload_needs_the_pin(pinned):
    r = pinned.post("/photos", files={"file": ("a.png", make_jpeg(RED), "image/png")})
    assert r.status_code == 401


def test_iphone_heic_photos_are_accepted(pinned):
    pillow_heif = pytest.importorskip("pillow_heif")
    pillow_heif.register_heif_opener()
    buf = io.BytesIO()
    Image.new("RGB", (320, 240), (40, 120, 200)).save(buf, "HEIF")
    r = pinned.post("/photos", files={"file": ("IMG_0001.HEIC", buf.getvalue(), "image/heic")}, headers=PIN)
    assert r.status_code == 201, r.text
    photo = r.json()
    assert (photo["width"], photo["height"]) == (320, 240)
    full = pinned.get(photo["url"], headers=PIN)
    assert full.content[:2] == b"\xff\xd8"  # stored as JPEG


def test_a_file_that_is_not_a_photo_says_so(pinned):
    r = pinned.post("/photos", files={"file": ("notes.png", b"hello", "image/png")}, headers=PIN)
    assert r.status_code == 400
    assert r.json()["detail"] == "The file is not an image"
