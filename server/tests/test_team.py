"""Team phones: ask for access, the admin approves, the phone uploads with its own key."""

from urllib.parse import unquote

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from tests.conftest import identity, make_jpeg

PIN = {"X-Admin-Pin": "2468"}
RED, GREEN = (255, 0, 0), (0, 255, 0)


@pytest.fixture
def server(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)
    with TestClient(app) as c:
        yield c


def ask(client, name="Priya", phone="+91 98450-12345"):
    return client.post("/team/requests", json={"name": name, "phone": phone})


def key(access):
    return {"X-Device-Token": access["token"]}


def upload(client, headers, colour=RED):
    return client.post("/photos", files={"file": ("a.png", make_jpeg(colour), "image/png")}, headers=headers)


def test_request_then_approve_then_upload(server, engine):
    engine.register(RED, [identity(1)])
    access = ask(server).json()
    assert access["status"] == "waiting"
    assert len(access["code"]) == 4 and access["token"]

    # Waiting: no uploads yet, and the phone can see it is waiting.
    assert upload(server, key(access)).status_code == 403
    me = server.get("/team/me", headers=key(access)).json()
    assert me["status"] == "waiting" and me["token"] is None

    team = server.get("/admin/team", headers=PIN).json()
    assert team[0]["name"] == "Priya" and team[0]["phone"] == "+919845012345"
    assert server.post(f"/admin/team/{access['id']}/approve", headers=PIN).status_code == 204

    assert server.get("/team/me", headers=key(access)).json()["status"] == "approved"
    photo = upload(server, key(access))
    assert photo.status_code == 201
    assert photo.json()["device_id"] == access["id"]
    assert server.post("/live/countdown", json={"seconds": 3}, headers=key(access)).status_code == 204
    team = server.get("/admin/team", headers=PIN).json()
    assert team[0]["photo_count"] == 1 and team[0]["last_seen"]


def test_team_phone_cannot_do_admin_things(server, engine):
    engine.register(RED, [identity(1)])
    access = ask(server).json()
    server.post(f"/admin/team/{access['id']}/approve", headers=PIN)
    photo = upload(server, key(access)).json()
    h = key(access)
    assert server.delete(f"/photos/{photo['id']}", headers=h).status_code == 401
    assert server.get("/admin/team", headers=h).status_code == 401
    assert server.post(f"/admin/team/{access['id']}/approve", headers=h).status_code == 401
    assert server.get("/photos?include_hidden=true", headers=h).status_code == 401
    assert server.delete("/data?confirm=everything", headers=h).status_code == 401


def test_removed_phone_stops_working_and_details_are_deleted(server, engine):
    engine.register(RED, [identity(1)])
    access = ask(server).json()
    server.post(f"/admin/team/{access['id']}/approve", headers=PIN)
    photo = upload(server, key(access)).json()
    assert server.delete(f"/admin/team/{access['id']}", headers=PIN).status_code == 204
    assert upload(server, key(access), GREEN).status_code == 401
    assert server.get("/team/me", headers=key(access)).status_code == 401
    assert server.get("/admin/team", headers=PIN).json() == []
    # The photo stays, without a name.
    assert server.get(f"/photos/{photo['id']}").json()["device_id"] is None


def test_wrong_key_is_refused(server):
    assert upload(server, {"X-Device-Token": "made-up"}).status_code == 401
    assert server.get("/team/me", headers={"X-Device-Token": "made-up"}).status_code == 401


def test_approved_phone_can_browse_a_locked_gallery(server, engine):
    engine.register(RED, [identity(1)])
    access = ask(server).json()
    server.post(f"/admin/team/{access['id']}/approve", headers=PIN)
    upload(server, key(access))
    server.put("/admin/settings", json={"gallery_pin": "1111"}, headers=PIN)
    assert server.get("/photos").status_code == 401
    assert server.get("/photos", headers=key(access)).status_code == 200
    assert server.get("/persons", headers=key(access)).status_code == 200


def test_whatsapp_link_carries_name_code_and_admin_link(server):
    server.put(
        "/admin/settings",
        json={"whatsapp_number": "+91 98450 00000", "public_url": "https://photos.example.com"},
        headers=PIN,
    )
    assert server.get("/admin/settings", headers=PIN).json()["whatsapp_number"] == "+919845000000"
    access = ask(server).json()
    url = access["whatsapp_url"]
    assert url.startswith("https://wa.me/919845000000?text=")
    text = unquote(url.split("text=", 1)[1])
    assert "Name: Priya" in text and f"Code: {access['code']}" in text
    assert f"https://photos.example.com/admin#team-{access['id']}" in text


def test_no_whatsapp_link_until_the_number_is_set(server):
    assert ask(server).json()["whatsapp_url"] is None


@pytest.mark.parametrize("phone", ["12", "call me", "+1 23"])
def test_phone_number_must_look_like_one(server, phone):
    assert ask(server, phone=phone).status_code == 422


def test_requests_are_rate_limited_per_address(server):
    for _ in range(5):
        assert ask(server).status_code == 201
    assert ask(server).status_code == 429


def test_admin_pin_still_uploads(server, engine):
    engine.register(RED, [identity(1)])
    r = upload(server, PIN)
    assert r.status_code == 201 and r.json()["device_id"] is None


def test_access_tells_the_phone_the_gallery_address(client):
    r = client.post("/team/requests", json={"name": "Priya", "phone": "+91 98450 12345"})
    assert r.json()["gallery_url"] == "http://testserver/"
    client.put("/admin/settings", json={"public_url": "https://photos.example.com"}, headers=PIN)
    me = client.get("/team/me", headers={"X-Device-Token": r.json()["token"]})
    assert me.json()["gallery_url"] == "https://photos.example.com/"


def test_team_phone_can_star_and_take_down_its_own_photos(server, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    mine, other = ask(server).json(), ask(server, name="Arun", phone="+91 90000 00001").json()
    for access in (mine, other):
        assert server.post(f"/admin/team/{access['id']}/approve", headers=PIN).status_code == 204
    photo = upload(server, key(mine)).json()["id"]
    theirs = upload(server, key(other), GREEN).json()["id"]

    # its own photo: star it, take it down, put it back
    r = server.patch(f"/photos/{photo}", json={"starred": True}, headers=key(mine))
    assert r.status_code == 200 and r.json()["starred"] is True
    assert server.patch(f"/photos/{photo}", json={"hidden": True}, headers=key(mine)).json()["hidden"] is True
    assert photo not in [p["id"] for p in server.get("/photos").json()]
    assert server.patch(f"/photos/{photo}", json={"hidden": False}, headers=key(mine)).json()["hidden"] is False
    assert photo in [p["id"] for p in server.get("/photos").json()]

    # not another phone's photo, not without a key, not after being removed from the team
    assert server.patch(f"/photos/{theirs}", json={"starred": True}, headers=key(mine)).status_code == 404
    assert server.patch(f"/photos/{photo}", json={"starred": False}).status_code == 401
    assert server.delete(f"/photos/{photo}", headers=key(mine)).status_code == 401
    assert server.patch(f"/photos/{photo}", json={"starred": False}, headers={"X-Device-Token": "made-up"}).status_code == 401

    # while the host approves photos, a phone can take one down but not put one in the gallery
    assert server.put("/admin/settings", json={"approval_required": True}, headers=PIN).status_code == 200
    waiting = upload(server, key(mine), (0, 0, 255)).json()["id"]
    assert server.patch(f"/photos/{waiting}", json={"hidden": False}, headers=key(mine)).status_code == 403
    assert server.patch(f"/photos/{photo}", json={"hidden": True}, headers=key(mine)).status_code == 200
    assert server.patch(f"/photos/{photo}", json={"hidden": False}, headers=key(mine)).status_code == 403
    assert server.patch(f"/photos/{photo}", json={"hidden": False}, headers=PIN).json()["hidden"] is False

    server.delete(f"/admin/team/{mine['id']}", headers=PIN)
    assert server.patch(f"/photos/{photo}", json={"starred": False}, headers=key(mine)).status_code == 401
