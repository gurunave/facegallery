"""Admin PIN, events, hiding, merging, moving faces, selfie search, zip, live screen."""
import io
import sqlite3
import zipfile

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from tests.conftest import identity, make_jpeg, upload, variant

RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)
PIN = {"X-Admin-Pin": "2468"}


@pytest.fixture
def pinned(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)
    with TestClient(app) as c:
        yield c


def post(client, colour, headers=None, **params):
    return client.post(
        "/photos", files={"file": ("p.png", make_jpeg(colour), "image/png")}, headers=headers or {}, params=params
    )


# ---- admin PIN -----------------------------------------------------------------
def test_pin_guards_changes_but_not_viewing(pinned, engine):
    engine.register(RED, [identity(1)])
    assert pinned.get("/health").json()["pin_required"] is True
    assert post(pinned, RED).status_code == 401
    assert post(pinned, RED, {"X-Admin-Pin": "0000"}).status_code == 401
    photo = post(pinned, RED, PIN).json()
    pid = photo["faces"][0]["person_id"]

    # Guests can look ...
    assert pinned.get("/photos").status_code == 200
    assert pinned.get(photo["url"]).status_code == 200
    assert pinned.get("/persons").status_code == 200
    # ... but not change anything.
    assert pinned.delete(f"/photos/{photo['id']}").status_code == 401
    assert pinned.patch(f"/persons/{pid}", json={"name": "X"}).status_code == 401
    assert pinned.delete(f"/persons/{pid}").status_code == 401
    assert pinned.patch(f"/photos/{photo['id']}", json={"hidden": True}).status_code == 401
    assert pinned.get("/events").status_code == 401
    assert pinned.delete("/data?confirm=everything").status_code == 401
    assert pinned.get("/admin").status_code == 401
    assert pinned.get("/admin", headers=PIN).status_code == 204
    assert pinned.patch(f"/persons/{pid}", json={"name": "X"}, headers=PIN).status_code == 200


def test_guessing_the_pin_gets_locked_out(pinned):
    for guess in range(10):
        assert pinned.get("/admin", headers={"X-Admin-Pin": f"{guess:04d}"}).status_code == 401
    assert pinned.get("/admin", headers={"X-Admin-Pin": "0010"}).status_code == 429
    # Even the right PIN waits out the lockout.
    assert pinned.get("/admin", headers=PIN).status_code == 429


def test_an_old_saved_pin_does_not_lock_the_phone_out(pinned, engine):
    """A phone with the wrong PIN saved sends it with every upload and page load:
    it keeps getting 'wrong PIN', and once the PIN is fixed it works at once."""
    engine.register(RED, [identity(1)])
    old = {"X-Admin-Pin": "0000"}
    for _ in range(30):
        assert post(pinned, RED, old).status_code == 401
        assert pinned.get("/photos?include_hidden=true", headers=old).status_code == 401
    assert post(pinned, RED, PIN).status_code == 201


# ---- hiding -------------------------------------------------------------------
def test_hidden_photos_leave_the_gallery_but_not_the_app(pinned, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    shown = post(pinned, RED, PIN).json()
    hidden = post(pinned, GREEN, PIN).json()
    r = pinned.patch(f"/photos/{hidden['id']}", json={"hidden": True}, headers=PIN)
    assert r.json()["hidden"] is True

    assert [p["id"] for p in pinned.get("/photos").json()] == [shown["id"]]
    assert pinned.get("/photos").headers["X-Total-Count"] == "1"
    assert len(pinned.get("/persons").json()) == 1  # only seen in the hidden photo
    for url in (hidden["url"], f"/photos/{hidden['id']}/preview", hidden["faces"][0]["thumb_url"]):
        assert pinned.get(url).status_code == 404
        assert pinned.get(url, headers=PIN).status_code == 200

    assert pinned.get("/photos?include_hidden=true").status_code == 401
    everything = pinned.get("/photos?include_hidden=true", headers=PIN).json()
    assert {p["id"] for p in everything} == {shown["id"], hidden["id"]}
    assert len(pinned.get("/persons?include_hidden=true", headers=PIN).json()) == 2

    pinned.patch(f"/photos/{hidden['id']}", json={"hidden": False}, headers=PIN)
    assert len(pinned.get("/photos").json()) == 2


# ---- events ---------------------------------------------------------------------
def test_events_keep_photos_and_people_apart(client, engine):
    alice = identity(1)
    engine.register(RED, [variant(alice, 1)])
    engine.register(GREEN, [variant(alice, 2)])
    first_event = client.get("/event").json()
    assert first_event["name"] == "My event"
    p1 = upload(client, RED).json()

    wedding = client.post("/events", json={"name": "Wedding"}).json()
    assert wedding["active"] is True
    assert client.get("/event").json()["name"] == "Wedding"
    p2 = upload(client, GREEN).json()
    assert p2["event_id"] == wedding["id"]
    # The same face in another event is a separate person.
    assert p2["faces"][0]["person_id"] != p1["faces"][0]["person_id"]
    assert [p["id"] for p in client.get("/photos").json()] == [p2["id"]]
    assert [p["id"] for p in client.get(f"/photos?event={first_event['id']}").json()] == [p1["id"]]

    events = {e["name"]: e for e in client.get("/events").json()}
    assert events["Wedding"]["photo_count"] == 1 and events["My event"]["photo_count"] == 1

    renamed = client.patch(f"/events/{first_event['id']}", json={"name": "Party", "active": True}).json()
    assert renamed["name"] == "Party" and renamed["active"] is True
    assert [p["id"] for p in client.get("/photos").json()] == [p1["id"]]

    assert client.delete(f"/events/{first_event['id']}").status_code == 204
    assert client.get(f"/photos/{p1['id']}").status_code == 404
    assert client.get("/event").json()["name"] == "Wedding"  # the remaining event takes over


def test_deleting_the_last_event_starts_a_fresh_one(client, engine):
    engine.register(RED, [identity(1)])
    upload(client, RED)
    only = client.get("/event").json()
    assert client.delete(f"/events/{only['id']}").status_code == 204
    fresh = client.get("/event").json()
    assert fresh["id"] != only["id"] and fresh["name"] == "My event"
    assert client.get("/photos").json() == []


def test_clear_all_needs_confirmation(client, engine, tmp_path):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    client.get(photo["faces"][0]["thumb_url"])
    client.post("/events", json={"name": "Second"})
    upload(client, RED)

    assert client.delete("/data").status_code == 400
    assert client.delete("/data?confirm=everything").status_code == 204
    events = client.get("/events").json()
    assert [e["name"] for e in events] == ["My event"]
    assert client.get("/photos").json() == [] and client.get("/persons").json() == []
    assert list((tmp_path / "photos").iterdir()) == []
    assert list((tmp_path / "thumbs").iterdir()) == []
    # New photos still get new ids.
    assert upload(client, RED).json()["id"] > photo["id"]


def test_old_databases_are_moved_into_an_event(tmp_path, engine):
    db = sqlite3.connect(tmp_path / "facegallery.db")
    db.executescript(
        """
        CREATE TABLE photos (id INTEGER PRIMARY KEY, filename TEXT NOT NULL, original_name TEXT,
            width INTEGER NOT NULL, height INTEGER NOT NULL, created_at TEXT NOT NULL);
        CREATE TABLE persons (id INTEGER PRIMARY KEY, name TEXT, embedding_sum BLOB NOT NULL,
            created_at TEXT NOT NULL);
        CREATE TABLE faces (id INTEGER PRIMARY KEY, photo_id INTEGER NOT NULL, person_id INTEGER NOT NULL,
            x1 REAL NOT NULL, y1 REAL NOT NULL, x2 REAL NOT NULL, y2 REAL NOT NULL, score REAL NOT NULL,
            embedding BLOB NOT NULL);
        INSERT INTO photos VALUES (7, 'old.jpg', 'old.jpg', 10, 10, '2026-01-01T00:00:00+00:00');
        """
    )
    db.commit()
    db.close()
    with TestClient(create_app(Settings(data_dir=tmp_path), engine=engine)) as c:
        photos = c.get("/photos").json()
        assert [p["id"] for p in photos] == [7]
        assert photos[0]["hidden"] is False
        assert c.get("/event").json()["name"] == "My event"


# ---- merging and moving faces ---------------------------------------------------------
def test_merge_two_people(client, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    a = upload(client, RED).json()["faces"][0]["person_id"]
    b = upload(client, GREEN).json()["faces"][0]["person_id"]
    client.patch(f"/persons/{a}", json={"name": "Asha"})

    assert client.post(f"/persons/{a}/merge", json={"into": a}).status_code == 400
    merged = client.post(f"/persons/{a}/merge", json={"into": b}).json()
    assert merged["id"] == b and merged["name"] == "Asha" and merged["photo_count"] == 2
    assert client.get(f"/persons/{a}").status_code == 404
    assert [p["id"] for p in client.get("/persons").json()] == [b]


def test_move_a_face_to_someone_else_or_someone_new(client, engine):
    alice, bob = identity(1), identity(2)
    engine.register(RED, [variant(alice, 1)])
    engine.register(GREEN, [variant(bob, 2)])
    p1 = upload(client, RED).json()
    p2 = upload(client, GREEN).json()
    face = p2["faces"][0]
    alice_id = p1["faces"][0]["person_id"]

    moved = client.patch(f"/faces/{face['id']}", json={"person_id": alice_id}).json()
    assert moved["faces"][0]["person_id"] == alice_id
    assert client.get(f"/persons/{face['person_id']}").status_code == 404  # Bob had no other face
    assert client.get(f"/persons/{alice_id}").json()["photo_count"] == 2

    fresh = client.patch(f"/faces/{face['id']}", json={"person_id": None}).json()
    new_id = fresh["faces"][0]["person_id"]
    assert new_id not in (alice_id, face["person_id"])
    assert client.get(f"/persons/{alice_id}").json()["photo_count"] == 1

    other_event = client.post("/events", json={"name": "Other"}).json()
    engine.register(BLUE, [identity(3)])
    outsider = upload(client, BLUE).json()["faces"][0]["person_id"]
    assert other_event["active"]
    assert client.patch(f"/faces/{face['id']}", json={"person_id": outsider}).status_code == 400


# ---- guests: selfie, zip ------------------------------------------------------------
def test_find_me_by_selfie(client, engine):
    alice, bob = identity(1), identity(2)
    engine.register(RED, [variant(alice, 1), variant(bob, 2)])
    photo = upload(client, RED).json()
    alice_id = next(f["person_id"] for f in photo["faces"] if f["bbox"][0] < 40)

    # The selfie: a big Alice and a small Bob in the background.
    from app.faces import DetectedFace

    engine.by_colour[BLUE] = [
        DetectedFace(bbox=(0, 0, 120, 120), score=0.9, embedding=variant(alice, 3)),
        DetectedFace(bbox=(150, 10, 170, 30), score=0.9, embedding=variant(bob, 4)),
    ]
    r = client.post("/search", files={"file": ("me.png", make_jpeg(BLUE), "image/png")})
    assert r.json() == {"person_id": alice_id, "faces_found": 2}

    engine.register(GREEN, [identity(9)])
    r = client.post("/search", files={"file": ("me.png", make_jpeg(GREEN), "image/png")})
    assert r.json() == {"person_id": None, "faces_found": 1}
    r = client.post("/search", files={"file": ("me.png", make_jpeg(WHITE), "image/png")})
    assert r.json() == {"person_id": None, "faces_found": 0}
    # Nothing is stored.
    assert len(client.get("/photos").json()) == 1


def test_download_photos_as_zip(client, engine):
    alice, bob = identity(1), identity(2)
    engine.register(RED, [variant(alice, 1)])
    engine.register(GREEN, [variant(alice, 2), variant(bob, 3)])
    engine.register(BLUE, [variant(bob, 4)])
    p1 = upload(client, RED).json()
    upload(client, GREEN)
    upload(client, BLUE)
    alice_id = p1["faces"][0]["person_id"]

    r = client.get(f"/photos.zip?person={alice_id}")
    assert r.status_code == 200
    assert r.headers["content-type"] == "application/zip"
    assert "face-gallery-photos.zip" in r.headers["content-disposition"]
    names = zipfile.ZipFile(io.BytesIO(r.content)).namelist()
    assert len(names) == 2 and all(n.endswith(".jpg") for n in names)
    assert len(zipfile.ZipFile(io.BytesIO(client.get("/photos.zip").content)).namelist()) == 3
    assert client.get("/photos.zip?person=999").status_code == 404


# ---- live screen ---------------------------------------------------------------------
def test_live_page_and_gallery_qr(client):
    page = client.get("/live")
    assert page.status_code == 200 and "/static/live.js" in page.text
    qr = client.get("/gallery-qr.svg")
    assert qr.status_code == 200 and qr.headers["content-type"] == "image/svg+xml"
    assert b"<svg" in qr.content
