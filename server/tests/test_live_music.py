"""Background music on the live screen: settings, the host's music files, and who may play them."""
import re
import typing
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import AdminConfig, create_app

PIN = {"X-Admin-Pin": "2468"}
MP3 = b"ID3\x03\x00\x00\x00\x00\x00\x00" + b"\xff\xfb\x90\x00" * 64
STATIC = Path(__file__).parent.parent / "app" / "static"


@pytest.fixture
def pinned(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)
    with TestClient(app) as c:
        yield c


def configure(client, **changes):
    r = client.put("/admin/settings", json=changes, headers=PIN)
    assert r.status_code == 200, r.text
    return r.json()


def add_music(client, name="Jingle Bell Rock.mp3", data=MP3):
    return client.post("/admin/music", files={"file": (name, data, "audio/mpeg")}, headers=PIN)


def test_music_is_off_until_the_host_turns_it_on(pinned):
    live = pinned.get("/live/config").json()
    assert live["music"] == "off"
    assert live["music_volume"] == 60
    assert live["music_tracks"] == []


def test_carols_settings_reach_the_live_screen(pinned):
    configure(pinned, live_music="carols", live_music_volume=35, live_music_songs=["jingle", "silent"])
    live = pinned.get("/live/config").json()
    assert (live["music"], live["music_volume"], live["music_songs"]) == ("carols", 35, ["jingle", "silent"])


@pytest.mark.parametrize("changes", [
    {"live_music": "radio"},
    {"live_music_volume": 101},
    {"live_music_volume": -1},
    {"live_music_songs": ["not-a-carol"]},
])
def test_bad_music_settings_are_refused(pinned, changes):
    assert pinned.put("/admin/settings", json=changes, headers=PIN).status_code == 422


def test_built_in_carols_match_the_settings():
    allowed = set(typing.get_args(typing.get_args(AdminConfig.model_fields["live_music_songs"].annotation)[0]))
    in_player = set(re.findall(r'id: "([a-z]+)", title:', (STATIC / "carols.js").read_text()))
    assert allowed == in_player == {"jingle", "deck", "wish", "silent"}


def test_host_adds_lists_plays_and_deletes_music(pinned):
    r = add_music(pinned)
    assert r.status_code == 201, r.text
    track = r.json()
    assert track["name"] == "Jingle Bell Rock.mp3"
    assert track["title"] == "Jingle Bell Rock"
    assert track["url"].startswith("/live/music/Jingle%20Bell%20Rock.mp3")

    # A second file with the same name is kept alongside, not over it.
    assert add_music(pinned).json()["name"] == "Jingle Bell Rock (2).mp3"
    assert [t["name"] for t in pinned.get("/admin/music", headers=PIN).json()] == [
        "Jingle Bell Rock (2).mp3", "Jingle Bell Rock.mp3",
    ]

    configure(pinned, live_music="mine")
    live = pinned.get("/live/config").json()
    assert live["music"] == "mine"
    assert len(live["music_tracks"]) == 2
    played = pinned.get(live["music_tracks"][1]["url"])
    assert played.status_code == 200
    assert played.headers["content-type"] == "audio/mpeg"
    assert played.content == MP3

    assert pinned.delete("/admin/music/Jingle%20Bell%20Rock.mp3", headers=PIN).status_code == 204
    assert [t["name"] for t in pinned.get("/admin/music", headers=PIN).json()] == ["Jingle Bell Rock (2).mp3"]


def test_only_the_host_manages_music(pinned):
    guest = TestClient(pinned.app)
    assert guest.post("/admin/music", files={"file": ("a.mp3", MP3, "audio/mpeg")}).status_code == 401
    add_music(pinned)
    assert guest.get("/admin/music").status_code == 401
    assert guest.delete("/admin/music/Jingle%20Bell%20Rock.mp3").status_code == 401


def test_music_files_only_play_while_the_live_screen_is_open(pinned):
    add_music(pinned)
    guest = TestClient(pinned.app)
    assert guest.get("/live/music/Jingle%20Bell%20Rock.mp3").status_code == 200
    configure(pinned, live_enabled=False)
    assert guest.get("/live/music/Jingle%20Bell%20Rock.mp3").status_code == 403
    assert guest.get("/live/config").json()["music"] == "off"


@pytest.mark.parametrize("name, status", [
    ("song.exe", 415),
    ("notes.txt", 415),
    ("empty.mp3", 400),
])
def test_only_music_files_are_accepted(pinned, name, status):
    data = b"" if name == "empty.mp3" else b"hello"
    assert add_music(pinned, name, data).status_code == status


def test_odd_file_names_are_cleaned(pinned):
    r = add_music(pinned, "../../Feliz Navidad ☃ <live>.MP3")
    assert r.status_code == 201
    assert r.json()["name"] == "Feliz Navidad live.mp3"


@pytest.mark.parametrize("name", ["..%2Ffacegallery.db", "facegallery.db", "nothing.mp3", ".hidden.mp3"])
def test_music_files_cannot_reach_other_files(pinned, name):
    assert pinned.get(f"/live/music/{name}").status_code == 404
    assert pinned.delete(f"/admin/music/{name}", headers=PIN).status_code == 404


def test_big_music_files_are_refused(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468", max_music_bytes=100), engine=engine)
    with TestClient(app) as c:
        assert add_music(c, data=b"\xff" * 101).status_code == 413
