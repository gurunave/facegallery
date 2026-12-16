"""Live screen extras (countdown, counter, screen-size copies) and guest extras (names, favourites)."""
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


def post(client, colour):
    r = client.post("/photos", files={"file": ("p.png", make_jpeg(colour), "image/png")}, headers=PIN)
    assert r.status_code == 201, r.text
    return r.json()


def configure(client, **changes):
    r = client.put("/admin/settings", json=changes, headers=PIN)
    assert r.status_code == 200, r.text
    return r.json()


# ---- settings -----------------------------------------------------------------------
def test_new_looks_are_saved_and_reach_the_pages(pinned):
    configure(pinned, live_theme="party", live_layout="mosaic", live_names=False,
              gallery_theme="midnight", gallery_layout="masonry", guest_naming=False, favourites_enabled=False)
    live = pinned.get("/live/config").json()
    assert (live["theme"], live["layout"], live["names"]) == ("party", "mosaic", False)
    assert live["motion"] and live["counter"] and live["countdown"]
    access = pinned.get("/access").json()
    assert (access["theme"], access["layout"]) == ("midnight", "masonry")
    assert access["guest_naming"] is False and access["favourites"] is False


def test_christmas_tv_themes_are_saved_and_offered_everywhere(pinned):
    import re
    import typing
    from pathlib import Path

    from app.main import AdminConfig

    static = Path(__file__).parent.parent / "app" / "static"
    allowed = set(typing.get_args(AdminConfig.model_fields["live_theme"].annotation))
    in_admin = set(re.findall(r'<option value="([a-z-]+)"', (static / "admin.html").read_text().split('name="live_theme"')[1].split("</select>")[0]))
    in_live = set(re.findall(r'^  "?([a-z-]+)"?: \{', (static / "live.js").read_text(), re.M))
    assert {"frost", "starlight", "candycane", "fireside"} <= allowed
    assert allowed == in_admin == in_live
    assert "elmeasure" in allowed and "body.theme-elmeasure" in (static / "live.css").read_text(encoding="utf8")
    assert "/static/elmeasure-logo.svg" in (static / "live.html").read_text(encoding="utf8")
    assert pinned.get("/static/elmeasure-logo.svg").headers["content-type"].startswith("image/svg")
    # the Elmeasure Christmas looks: at least ten, each with its own styles and art
    elx = sorted(t for t in allowed if t.startswith("elx-"))
    elx_css = (static / "live-elx.css").read_text(encoding="utf8")
    live_js = (static / "live.js").read_text(encoding="utf8")
    assert len(elx) >= 10
    for theme in elx:
        assert f"body.theme-{theme} " in elx_css and f'"{theme}"(' in live_js
    assert "/static/live-elx.css" in (static / "live.html").read_text(encoding="utf8")
    assert pinned.get("/static/live-elx.css").status_code == 200
    for theme in ["frost", "starlight", "candycane", "fireside", "elmeasure", *elx]:
        configure(pinned, live_theme=theme)
        assert pinned.get("/live/config").json()["theme"] == theme


def test_live_layouts_are_saved_and_offered_on_the_admin_page(pinned):
    import re
    import typing
    from pathlib import Path

    from app.main import AdminConfig

    static = Path(__file__).parent.parent / "app" / "static"
    allowed = set(typing.get_args(AdminConfig.model_fields["live_layout"].annotation))
    admin = (static / "admin.html").read_text()
    in_admin = set(re.findall(r'<option value="([a-z-]+)"', admin.split('name="live_layout"')[1].split("</select>")[0]))
    assert {"polaroid", "pair", "filmstrip", "spotlight"} <= allowed
    assert allowed == in_admin
    live_js = (static / "live.js").read_text()
    for layout in ["polaroid", "pair", "filmstrip", "spotlight"]:
        assert f'"{layout}"' in live_js
        configure(pinned, live_layout=layout)
        assert pinned.get("/live/config").json()["layout"] == layout


def test_live_photo_size_is_saved_and_offered_on_the_admin_page(pinned):
    import re
    import typing
    from pathlib import Path

    from app.main import AdminConfig

    static = Path(__file__).parent.parent / "app" / "static"
    allowed = set(typing.get_args(AdminConfig.model_fields["live_size"].annotation))
    admin = (static / "admin.html").read_text()
    in_admin = set(re.findall(r'<option value="([a-z-]+)"', admin.split('name="live_size"')[1].split("</select>")[0]))
    assert allowed == in_admin == {"normal", "large", "full"}
    assert pinned.get("/live/config").json()["size"] == "normal"
    for size in ["large", "full", "normal"]:
        configure(pinned, live_size=size)
        assert pinned.get("/live/config").json()["size"] == size
    assert pinned.put("/admin/settings", json={"live_size": "huge"}, headers=PIN).status_code == 422


def test_admin_photo_groupings_are_all_offered_and_handled():
    import re
    from pathlib import Path

    static = Path(__file__).parent.parent / "app" / "static"
    html = (static / "admin.html").read_text()
    offered = set(re.findall(r'<option value="([a-z]*)"', html.split('id="photo-group"')[1].split("</select>")[0]))
    js = (static / "admin.js").read_text()
    handled = set(re.findall(r"^  ([a-z]+)\(p\) \{", js.split("const GROUPINGS = {")[1].split("\n};")[0], re.M))
    assert "" in offered  # no grouping
    assert offered - {""} == handled
    assert {"hour", "day", "device", "person", "status"} <= handled


def test_unknown_looks_are_refused(pinned):
    for key, value in [("live_theme", "disco"), ("live_layout", "grid"), ("gallery_theme", "neon"), ("gallery_layout", "list")]:
        assert pinned.put("/admin/settings", json={key: value}, headers=PIN).status_code == 422


# ---- live screen ----------------------------------------------------------------------
def test_countdown_needs_the_admin_pin_and_reaches_the_live_screen(pinned):
    assert pinned.get("/live/pulse").json()["countdown"] is None
    assert pinned.post("/live/countdown", json={"seconds": 3}).status_code == 401
    assert pinned.post("/live/countdown", json={"seconds": 30}, headers=PIN).status_code == 422
    assert pinned.post("/live/countdown", json={"seconds": 3}, headers=PIN).status_code == 204
    shot = pinned.get("/live/pulse").json()["countdown"]
    assert shot["id"] == 1 and 2000 < shot["ends_in_ms"] <= 3000
    configure(pinned, live_countdown=False)
    assert pinned.get("/live/pulse").json()["countdown"] is None


def test_counter_counts_visible_photos_of_the_current_event(pinned):
    for colour in (RED, GREEN, BLUE):
        post(pinned, colour)
    assert pinned.get("/live/pulse").json()["total"] == 3
    first = pinned.get("/photos").json()[-1]
    pinned.patch(f"/photos/{first['id']}", json={"hidden": True}, headers=PIN)
    assert pinned.get("/live/pulse").json()["total"] == 2
    configure(pinned, live_starred_only=True)
    assert pinned.get("/live/pulse").json()["total"] == 0


def test_pulse_follows_the_live_screen_access(pinned):
    configure(pinned, live_enabled=False)
    assert pinned.get("/live/pulse").status_code == 403
    configure(pinned, live_enabled=True, live_pin="1111")
    pinned.cookies.clear()
    assert pinned.get("/live/pulse").status_code == 403
    assert pinned.post("/access", json={"pin": "1111", "scope": "live"}).status_code == 204
    assert pinned.get("/live/pulse").status_code == 200


def test_screen_copy_is_bigger_than_the_grid_copy_and_goes_with_the_photo(pinned, tmp_path):
    photo = post(pinned, RED)
    screen = pinned.get(f"/photos/{photo['id']}/preview?size=screen")
    assert screen.status_code == 200 and screen.headers["content-type"] == "image/jpeg"
    assert (tmp_path / "thumbs" / f"screen-{photo['id']}.jpg").exists()
    assert pinned.get(f"/photos/{photo['id']}/preview?size=huge").status_code == 422
    pinned.delete(f"/photos/{photo['id']}", headers=PIN)
    assert not (tmp_path / "thumbs" / f"screen-{photo['id']}.jpg").exists()


# ---- favourites -------------------------------------------------------------------------
def test_photos_can_be_listed_and_zipped_by_id(pinned):
    ids = [post(pinned, c)["id"] for c in (RED, GREEN, BLUE)]
    r = pinned.get("/photos", params=[("id", ids[0]), ("id", ids[2])])
    assert [p["id"] for p in r.json()] == [ids[2], ids[0]] and r.headers["X-Total-Count"] == "2"
    # An empty favourites list shows nothing, not everything.
    assert pinned.get("/photos?ids=true").json() == []
    z = pinned.get("/photos.zip", params=[("id", ids[1])])
    assert z.status_code == 200 and z.headers["content-type"] == "application/zip"


# ---- guests name themselves ----------------------------------------------------------
def test_guest_name_waits_for_approval(pinned, engine):
    engine.register(RED, [identity(1)])
    photo = post(pinned, RED)
    person = photo["faces"][0]["person_id"]
    assert pinned.post(f"/persons/{person}/name", json={"name": "  Priya   K "}).status_code == 204
    assert pinned.post(f"/persons/{person}/name", json={"name": "Priya K"}).status_code == 204  # same name once
    assert pinned.get("/persons").json()[0]["name"] is None
    assert pinned.get("/admin/name-suggestions").status_code == 401
    suggestions = pinned.get("/admin/name-suggestions", headers=PIN).json()
    assert [s["name"] for s in suggestions] == ["Priya K"]
    assert pinned.get("/admin/stats", headers=PIN).json()["name_suggestions"] == 1
    r = pinned.post(f"/admin/name-suggestions/{suggestions[0]['id']}/approve", headers=PIN)
    assert r.status_code == 200 and r.json()["name"] == "Priya K"
    assert pinned.get("/admin/name-suggestions", headers=PIN).json() == []
    # Named now: no more suggestions.
    assert pinned.post(f"/persons/{person}/name", json={"name": "Someone"}).status_code == 409


def test_guest_names_can_be_rejected_limited_and_turned_off(pinned, engine):
    engine.register(RED, [identity(1)])
    person = post(pinned, RED)["faces"][0]["person_id"]
    for i in range(5):
        assert pinned.post(f"/persons/{person}/name", json={"name": f"Name {i}"}).status_code == 204
    assert pinned.post(f"/persons/{person}/name", json={"name": "One more"}).status_code == 429
    first = pinned.get("/admin/name-suggestions", headers=PIN).json()[0]
    assert pinned.delete(f"/admin/name-suggestions/{first['id']}", headers=PIN).status_code == 204
    assert len(pinned.get("/admin/name-suggestions", headers=PIN).json()) == 4
    # The host naming them settles the rest.
    pinned.patch(f"/persons/{person}", json={"name": "Arjun"}, headers=PIN)
    assert pinned.get("/admin/name-suggestions", headers=PIN).json() == []
    configure(pinned, guest_naming=False)
    engine.register(GREEN, [identity(2)])
    other = post(pinned, GREEN)["faces"][0]["person_id"]
    assert pinned.post(f"/persons/{other}/name", json={"name": "X"}).status_code == 403
    assert pinned.post("/persons/9999/name", json={"name": "X"}).status_code in (403, 404)


def test_suggestions_go_when_the_person_is_deleted(pinned, engine):
    engine.register(RED, [identity(1)])
    person = post(pinned, RED)["faces"][0]["person_id"]
    pinned.post(f"/persons/{person}/name", json={"name": "Meera"})
    pinned.delete(f"/persons/{person}", headers=PIN)
    assert pinned.get("/admin/name-suggestions", headers=PIN).json() == []


def test_host_picks_photos_for_the_live_screen(pinned):
    a, b = post(pinned, (200, 10, 10)), post(pinned, (10, 200, 10))
    assert pinned.get("/live/pulse").json()["show"] == {"id": 0, "ids": [], "only": False}
    assert pinned.post("/live/show", json={"ids": [a["id"]]}).status_code == 401
    # show next: unknown and hidden photos are left out, doubles too
    pinned.patch(f"/photos/{b['id']}", json={"hidden": True}, headers=PIN)
    r = pinned.post("/live/show", json={"ids": [a["id"], a["id"], b["id"], 999]}, headers=PIN)
    assert r.json() == {"id": 1, "ids": [a["id"]], "only": False}
    assert pinned.get("/live/pulse").json()["show"] == r.json()
    # only these, then back to all photos
    pinned.patch(f"/photos/{b['id']}", json={"hidden": False}, headers=PIN)
    r = pinned.post("/live/show", json={"ids": [b["id"], a["id"]], "only": True}, headers=PIN)
    assert r.json() == {"id": 2, "ids": [b["id"], a["id"]], "only": True}
    assert pinned.get("/live/show", headers=PIN).json()["only"] is True
    r = pinned.post("/live/show", json={"ids": [], "only": True}, headers=PIN)
    assert r.json() == {"id": 3, "ids": [], "only": False}


def test_live_and_admin_pages_know_about_picked_photos():
    from app.main import STATIC_DIR

    live = (STATIC_DIR / "live.js").read_text(encoding="utf8")
    admin = (STATIC_DIR / "admin.js").read_text(encoding="utf8")
    html = (STATIC_DIR / "admin.html").read_text(encoding="utf8")
    assert "applyPick(data.show)" in live and "onlyIds" in live
    assert 'data-live="next"' in html and 'data-live="only"' in html and 'id="live-only-clear"' in html
    assert '"/live/show"' in admin


def test_live_themes_can_take_turns(pinned):
    from app.main import AdminConfig, STATIC_DIR, theme_now

    # one theme (the default): the chosen theme, and it never changes by itself
    configure(pinned, live_theme="frost")
    live = pinned.get("/live/config").json()
    assert live["theme"] == "frost" and live["theme_next_in"] is None

    # themes taking turns, one after another: each stays for the set time, then the next, round and round
    turns = ["elx-snow", "elx-star", "gold"]
    cfg = AdminConfig(live_theme="frost", live_theme_mode="rotate", live_theme_set=turns, live_theme_minutes=5)
    start = 300 * 3 * 1000  # the start of a round
    assert [theme_now(cfg, start + 300 * i)[0] for i in range(7)] == [*turns, *turns, turns[0]]
    assert theme_now(cfg, start + 10) == ("elx-snow", 290)
    assert theme_now(cfg, start + 299)[0] == "elx-snow" and theme_now(cfg, start + 300)[0] == "elx-star"

    # random: every theme once per round, never the same one twice in a row, the same answer for every screen
    cfg = cfg.model_copy(update={"live_theme_order": "random", "live_theme_set": turns + ["party", "elx-pine"]})
    shown = [theme_now(cfg, start + 300 * i)[0] for i in range(200)]
    assert all(sorted(shown[i:i + 5]) == sorted(cfg.live_theme_set) for i in range(0, 200, 5))
    assert all(a != b for a, b in zip(shown, shown[1:]))
    assert len({tuple(shown[i:i + 5]) for i in range(0, 200, 5)}) > 5  # the rounds are not all alike
    assert shown == [theme_now(cfg, start + 300 * i)[0] for i in range(200)]

    # one ticked theme just shows; none ticked falls back to the single theme
    assert theme_now(cfg.model_copy(update={"live_theme_set": ["gold"]})) == ("gold", None)
    assert theme_now(cfg.model_copy(update={"live_theme_set": []})) == ("frost", None)

    # through the admin settings and the live screen's own config
    configure(pinned, live_theme_mode="rotate", live_theme_set=turns, live_theme_minutes=2, live_theme_order="order")
    live = pinned.get("/live/config").json()
    assert live["theme"] in turns and 1 <= live["theme_next_in"] <= 120
    saved = pinned.get("/admin/settings", headers=PIN).json()
    assert saved["live_theme_set"] == turns and saved["live_theme_minutes"] == 2
    for bad in ({"live_theme_set": ["nope"]}, {"live_theme_minutes": 0}, {"live_theme_mode": "sometimes"}):
        assert pinned.put("/admin/settings", json=bad, headers=PIN).status_code == 422
    configure(pinned, live_theme_mode="one")
    assert pinned.get("/live/config").json()["theme"] == "frost"

    # the pages: the admin page offers it, the live screen fades between looks
    html = (STATIC_DIR / "admin.html").read_text(encoding="utf8")
    admin = (STATIC_DIR / "admin.js").read_text(encoding="utf8")
    assert 'name="live_theme_mode"' in html and 'name="live_theme_minutes"' in html and 'name="live_theme_order"' in html
    assert "live_theme_set: turns" in admin
    assert 'id="veil"' in (STATIC_DIR / "live.html").read_text(encoding="utf8")
