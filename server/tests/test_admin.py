"""The web admin page and the settings it controls."""
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from tests.conftest import identity, make_jpeg

RED, GREEN, BLUE = (255, 0, 0), (0, 255, 0), (0, 0, 255)
PIN = {"X-Admin-Pin": "2468"}


@pytest.fixture
def pinned(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)
    with TestClient(app) as c:
        yield c


def post(client, colour, headers=PIN):
    r = client.post("/photos", files={"file": ("p.png", make_jpeg(colour), "image/png")}, headers=headers)
    assert r.status_code == 201, r.text
    return r.json()


def configure(client, **changes):
    r = client.put("/admin/settings", json=changes, headers=PIN)
    assert r.status_code == 200, r.text
    return r.json()


def guest(client):
    """A fresh browser with no cookies, on the same server."""
    client.cookies.clear()
    return client


# ---- the page and signing in ----------------------------------------------------
def test_browsers_get_the_admin_page_and_the_app_still_gets_its_pin_check(pinned):
    page = pinned.get("/admin", headers={"Accept": "text/html,application/xhtml+xml"})
    assert page.status_code == 200 and "Face Gallery admin" in page.text
    assert pinned.get("/admin").status_code == 401
    assert pinned.get("/admin", headers=PIN).status_code == 204
    # A browser sending the PIN header gets the check, not the page.
    assert pinned.get("/admin", headers={**PIN, "Accept": "text/html"}).status_code == 204


def test_settings_need_the_admin_pin(pinned):
    assert pinned.get("/admin/settings").status_code == 401
    assert pinned.put("/admin/settings", json={"gallery_open": False}).status_code == 401
    assert pinned.get("/admin/stats").status_code == 401
    assert pinned.post("/admin/session").status_code == 401
    assert pinned.get("/admin/settings", headers=PIN).json()["gallery_open"] is True


def test_admin_cookie_shows_hidden_photos_but_cannot_change_anything(pinned, engine):
    engine.register(RED, [identity(1)])
    photo = post(pinned, RED)
    pinned.patch(f"/photos/{photo['id']}", json={"hidden": True}, headers=PIN)
    assert pinned.get(f"/photos/{photo['id']}/preview").status_code == 404

    assert pinned.post("/admin/session", headers=PIN).status_code == 204
    assert pinned.get(f"/photos/{photo['id']}/preview").status_code == 200
    assert pinned.get(photo["faces"][0]["thumb_url"]).status_code == 200
    # Changes still need the header, so another site can't use the cookie.
    assert pinned.delete(f"/photos/{photo['id']}").status_code == 401

    pinned.delete("/admin/session")
    pinned.cookies.clear()
    assert pinned.get(f"/photos/{photo['id']}/preview").status_code == 404


def test_pin_lockout_still_applies_to_the_admin_page(pinned):
    for guess in range(10):
        assert pinned.post("/admin/session", headers={"X-Admin-Pin": f"9{guess:03d}"}).status_code == 401
    assert pinned.post("/admin/session", headers=PIN).status_code == 429


# ---- photo moderation ------------------------------------------------------------
def test_approval_mode_holds_new_photos_back(pinned, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    before = post(pinned, RED)
    configure(pinned, approval_required=True)
    waiting = post(pinned, GREEN)
    assert waiting["pending"] and waiting["hidden"] and not before["pending"]

    assert [p["id"] for p in pinned.get("/photos").json()] == [before["id"]]
    assert len(pinned.get("/persons").json()) == 1
    queue = pinned.get("/photos?status=pending", headers=PIN)
    assert [p["id"] for p in queue.json()] == [waiting["id"]]
    assert pinned.get("/photos?status=pending").status_code == 401

    approved = pinned.patch(f"/photos/{waiting['id']}", json={"hidden": False}, headers=PIN).json()
    assert not approved["pending"] and not approved["hidden"]
    assert len(pinned.get("/photos").json()) == 2
    assert pinned.get("/admin/stats", headers=PIN).json()["pending"] == 0


def test_stars_and_bulk_actions(pinned, engine):
    for colour, seed in ((RED, 1), (GREEN, 2), (BLUE, 3)):
        engine.register(colour, [identity(seed)])
    a, b, c = post(pinned, RED), post(pinned, GREEN), post(pinned, BLUE)

    r = pinned.post("/photos/bulk", json={"ids": [a["id"], b["id"]], "action": "star"}, headers=PIN)
    assert r.status_code == 204
    starred = pinned.get("/photos?status=starred").json()  # guests may ask for highlights
    assert {p["id"] for p in starred} == {a["id"], b["id"]}
    assert all(p["starred"] for p in starred)

    pinned.post("/photos/bulk", json={"ids": [b["id"]], "action": "hide"}, headers=PIN)
    assert [p["id"] for p in pinned.get("/photos?status=hidden", headers=PIN).json()] == [b["id"]]
    assert [p["id"] for p in pinned.get("/photos?status=starred").json()] == [a["id"]]

    pinned.post("/photos/bulk", json={"ids": [a["id"], c["id"], 999], "action": "delete"}, headers=PIN)
    assert [p["id"] for p in pinned.get("/photos?include_hidden=true", headers=PIN).json()] == [b["id"]]
    assert pinned.post("/photos/bulk", json={"ids": [b["id"]], "action": "delete"}).status_code == 401

    stats = pinned.get("/admin/stats", headers=PIN).json()
    assert stats["photos"] == 1 and stats["hidden"] == 1 and stats["starred"] == 1


def test_old_hide_requests_still_work(pinned, engine):
    engine.register(RED, [identity(1)])
    photo = post(pinned, RED)
    r = pinned.patch(f"/photos/{photo['id']}", json={"hidden": True}, headers=PIN)
    assert r.json()["hidden"] is True and r.json()["starred"] is False


# ---- gallery access ----------------------------------------------------------------
def test_guest_pin_locks_the_gallery_until_entered(pinned, engine):
    engine.register(RED, [identity(1)])
    photo = post(pinned, RED)
    configure(pinned, gallery_pin="1225")

    g = guest(pinned)
    assert g.get("/access").json()["gallery"] == "pin"
    for path in ("/photos", "/persons", "/event", f"/photos/{photo['id']}/preview", photo["url"], "/photos.zip"):
        assert g.get(path).status_code == 401, path
    # The app with the admin PIN still sees everything.
    assert g.get("/photos", headers=PIN).status_code == 200

    assert g.post("/access", json={"pin": "0000"}).status_code == 401
    assert g.post("/access", json={"pin": "1225"}).status_code == 204
    assert g.get("/access").json()["gallery"] == "open"
    assert g.get("/photos").status_code == 200

    # Changing the PIN signs guests out.
    configure(g, gallery_pin="7777")
    assert g.get("/photos").status_code == 401


def test_guessing_the_guest_pin_gets_locked_out(pinned):
    configure(pinned, gallery_pin="1225")
    for guess in range(10):
        assert pinned.post("/access", json={"pin": f"5{guess:03d}"}).status_code == 401
    assert pinned.post("/access", json={"pin": "1225"}).status_code == 429
    # The guest lockout doesn't lock the booth out of uploads.
    assert pinned.get("/admin", headers=PIN).status_code == 204


def test_closed_and_expired_galleries(pinned, engine):
    engine.register(RED, [identity(1)])
    post(pinned, RED)
    configure(pinned, gallery_open=False, closed_message="Back after lunch")
    g = guest(pinned)
    access = g.get("/access").json()
    assert access["gallery"] == "closed" and access["message"] == "Back after lunch"
    assert g.get("/photos").status_code == 403

    past = (datetime.now(timezone.utc) - timedelta(minutes=1)).isoformat()
    configure(pinned, gallery_open=True, gallery_expires_at=past)
    assert g.get("/access").json()["gallery"] == "expired"
    assert g.get("/photos").status_code == 403

    future = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    configure(pinned, gallery_expires_at=future)
    assert g.get("/photos").status_code == 200
    cfg = configure(pinned, clear_expiry=True)
    assert cfg["gallery_expires_at"] is None


def test_downloads_can_be_turned_off(pinned, engine):
    engine.register(RED, [identity(1)])
    photo = post(pinned, RED)
    configure(pinned, downloads_enabled=False)
    g = guest(pinned)
    assert g.get("/access").json()["downloads"] is False
    assert g.get(photo["url"]).status_code == 200  # still viewable
    assert g.get(f"{photo['url']}&download=true").status_code == 403
    assert g.get("/photos.zip").status_code == 403
    assert g.get("/photos.zip", headers=PIN).status_code == 200


def test_bad_settings_are_refused(pinned):
    assert pinned.put("/admin/settings", json={"live_interval": 1}, headers=PIN).status_code == 422
    assert pinned.put("/admin/settings", json={"live_theme": "disco"}, headers=PIN).status_code == 422


# ---- live screen -----------------------------------------------------------------------
def test_live_screen_settings(pinned, engine):
    engine.register(RED, [identity(1)])
    post(pinned, RED)
    configure(pinned, live_interval=12, live_theme="plain", live_title="Team day", live_starred_only=True)
    cfg = pinned.get("/live/config").json()
    assert cfg["status"] == "open" and cfg["interval"] == 12 and cfg["theme"] == "plain"
    assert cfg["title"] == "Team day" and cfg["starred_only"] is True

    configure(pinned, live_enabled=False)
    assert pinned.get("/live/config").json()["status"] == "off"


def test_live_pin_keeps_the_screen_working_while_the_gallery_is_closed(pinned, engine):
    engine.register(RED, [identity(1)])
    post(pinned, RED)
    configure(pinned, gallery_open=False, live_pin="4321")
    screen = guest(pinned)
    cfg = screen.get("/live/config").json()
    assert cfg["status"] == "pin" and cfg["pin_scope"] == "live"
    assert screen.get("/photos").status_code == 403
    assert screen.post("/access", json={"pin": "4321", "scope": "live"}).status_code == 204
    assert screen.get("/live/config").json()["status"] == "open"
    assert screen.get("/photos").status_code == 200

    # Turning the live screen off takes that access away again.
    configure(screen, live_enabled=False)
    assert screen.get("/photos").status_code == 403


def test_live_screen_asks_for_the_gallery_pin_when_it_has_none(pinned):
    configure(pinned, gallery_pin="1225")
    screen = guest(pinned)
    cfg = screen.get("/live/config").json()
    assert cfg["status"] == "pin" and cfg["pin_scope"] == "gallery"


# ---- events -----------------------------------------------------------------------------
def test_event_links_and_qr(pinned, engine):
    engine.register(RED, [identity(1)])
    first = post(pinned, RED)
    second_event = pinned.post("/events", json={"name": "Day two"}, headers=PIN).json()
    assert pinned.get(f"/event?id={first['event_id']}").json()["id"] == first["event_id"]
    assert pinned.get("/event?id=9999").status_code == 404
    assert [p["id"] for p in pinned.get(f"/photos?event={first['event_id']}").json()] == [first["id"]]
    qr = pinned.get(f"/gallery-qr.svg?event={second_event['id']}")
    assert qr.status_code == 200 and qr.headers["content-type"].startswith("image/svg")


def test_admin_pin_can_be_changed_from_the_admin_page(tmp_path, engine):
    from fastapi.testclient import TestClient

    from app.config import Settings
    from app.main import create_app

    old, new = {"X-Admin-Pin": "2468"}, {"X-Admin-Pin": "97531"}
    with TestClient(create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)) as c:
        assert c.post("/admin/pin", json={"current": "2468", "new": "97531"}).status_code == 401
        assert c.post("/admin/pin", json={"current": "0000", "new": "97531"}, headers=old).status_code == 403
        assert c.post("/admin/pin", json={"current": "2468", "new": "12"}, headers=old).status_code == 422
        assert c.post("/admin/pin", json={"current": "2468", "new": "97531"}, headers=old).status_code == 204
        c.cookies.clear()
        assert c.get("/admin/settings", headers=old).status_code == 401
        assert c.get("/admin/settings", headers=new).status_code == 200
    # it is still the PIN after a restart
    with TestClient(create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)) as c:
        assert c.get("/admin/settings", headers=old).status_code == 401
        assert c.get("/admin/settings", headers=new).status_code == 200
    # ... until ADMIN_PIN is changed in the server's settings: that one counts again
    with TestClient(create_app(Settings(data_dir=tmp_path, admin_pin="1357"), engine=engine)) as c:
        assert c.get("/admin/settings", headers=new).status_code == 401
        assert c.get("/admin/settings", headers={"X-Admin-Pin": "1357"}).status_code == 200
