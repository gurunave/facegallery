"""Cache headers: tagged images and scripts are kept, everything else is checked every time."""

import re

from tests.conftest import identity, upload

RED, GREEN = (255, 0, 0), (0, 255, 0)
KEEP_PRIVATE = "private, max-age=31536000, immutable"


def test_tagged_images_are_kept_by_the_browser_only(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    person = client.get("/persons").json()[0]
    for url in (photo["url"], photo["preview_url"], photo["faces"][0]["thumb_url"], person["cover_url"]):
        assert "?v=" in url
        r = client.get(url)
        assert r.status_code == 200
        # "private": Cloudflare never keeps a photo, so gallery PINs and hiding still apply.
        assert r.headers["cache-control"] == KEEP_PRIVATE, url


def test_untagged_or_wrong_tag_images_are_checked_every_time(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    for url in (f"/photos/{photo['id']}/preview", f"/photos/{photo['id']}/image?v=wrong"):
        assert client.get(url).headers["cache-control"] == "private, no-cache"


def test_reused_photo_id_gets_a_new_tag_and_face_thumb(client, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    first = upload(client, RED).json()
    old_thumb = client.get(first["faces"][0]["thumb_url"]).content
    client.delete(f"/photos/{first['id']}")
    second = upload(client, GREEN).json()
    # SQLite may hand out the same ids again; the tags must differ so no browser shows the old photo.
    assert second["url"] != first["url"]
    assert second["faces"][0]["thumb_url"] != first["faces"][0]["thumb_url"]
    if second["faces"][0]["id"] == first["faces"][0]["id"]:
        assert client.get(second["faces"][0]["thumb_url"]).content != old_thumb


def test_hidden_photo_is_gone_even_with_its_tag(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    client.patch(f"/photos/{photo['id']}", json={"hidden": True})
    assert client.get(photo["preview_url"]).status_code == 404


def test_pages_link_tagged_scripts_that_are_kept_for_a_year(client):
    for page in ("/", "/live"):
        r = client.get(page)
        assert r.headers["cache-control"] == "no-cache"
        links = re.findall(r'"(/static/[^"]+\.(?:js|css)\?v=[0-9a-f]+)"', r.text)
        assert len(links) == 2, page
        for link in links:
            got = client.get(link)
            assert got.status_code == 200
            assert got.headers["cache-control"] == "public, max-age=31536000, immutable"
    admin = client.get("/admin", headers={"accept": "text/html"})
    assert "/static/admin.js?v=" in admin.text


def test_static_without_the_current_tag_is_checked(client):
    assert client.get("/static/gallery.js").headers["cache-control"] == "no-cache"
    assert client.get("/static/gallery.js?v=old").headers["cache-control"] == "no-cache"
    assert client.get("/static/fonts/Figtree.woff2").headers["cache-control"] == "public, max-age=2592000"
