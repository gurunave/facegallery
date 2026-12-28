"""Cache headers: tagged images and scripts are kept, everything else is checked every time."""

import re

from tests.conftest import identity, upload

RED, GREEN = (255, 0, 0), (0, 255, 0)
KEEP_PRIVATE = "private, max-age=31536000, immutable"
KEEP_SHARED = "public, max-age=31536000, s-maxage=86400, immutable"


def image_urls(client, photo):
    person = client.get("/persons?include_hidden=true").json()[0]
    return (photo["url"], photo["preview_url"], photo["faces"][0]["thumb_url"], person["cover_url"])


def test_tagged_images_of_an_open_gallery_may_be_kept_by_cloudflare(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    for url in image_urls(client, photo):
        assert "?v=" in url
        r = client.get(url)
        assert r.status_code == 200
        assert r.headers["cache-control"] == KEEP_SHARED, url


def test_tagged_images_are_kept_by_the_browser_only_when_the_gallery_is_not_open_to_all(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    urls = image_urls(client, photo)
    for change in ({"gallery_pin": "2468"}, {"gallery_pin": "", "gallery_expires_at": "2999-01-01T00:00:00Z"}):
        assert client.put("/admin/settings", json=change).status_code == 200
        if change.get("gallery_pin"):
            assert client.post("/access", json={"pin": "2468"}).status_code == 204
        for url in urls:
            r = client.get(url)
            assert r.status_code == 200
            # "private": Cloudflare never keeps a photo, so the PIN or end date still applies.
            assert r.headers["cache-control"] == KEEP_PRIVATE, (change, url)


def test_a_hidden_photo_is_never_kept_by_cloudflare(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    urls = image_urls(client, photo)
    client.patch(f"/photos/{photo['id']}", json={"hidden": True})
    for url in urls:
        r = client.get(url)
        # Guests get "not found"; an admin who can still open it gets a private copy.
        assert r.status_code == 404 or r.headers["cache-control"] == KEEP_PRIVATE, url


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
    # The live page also loads carols.js (its background music) and live-elx.css (the Elmeasure Christmas looks).
    for page, scripts in (("/", 2), ("/live", 4)):
        r = client.get(page)
        assert r.headers["cache-control"] == "private, no-cache"
        links = re.findall(r'"(/static/[^"]+\.(?:js|css)\?v=[0-9a-f]+)"', r.text)
        assert len(links) == scripts, page
        for link in links:
            got = client.get(link)
            assert got.status_code == 200
            assert got.headers["cache-control"] == "public, max-age=31536000, immutable"
    admin = client.get("/admin", headers={"accept": "text/html"})
    assert "/static/admin.js?v=" in admin.text


def test_static_without_the_current_tag_is_checked(client):
    assert client.get("/static/gallery.js").headers["cache-control"] == "private, no-cache"
    assert client.get("/static/gallery.js?v=old").headers["cache-control"] == "private, no-cache"
    assert client.get("/static/fonts/Figtree.woff2").headers["cache-control"] == "public, max-age=2592000"


def test_browsers_get_webp_and_others_jpeg(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    for url in (photo["preview_url"], photo["view_url"]):
        webp = client.get(url, headers={"accept": "image/avif,image/webp,*/*"})
        assert webp.headers["content-type"] == "image/webp"
        assert webp.content[8:12] == b"WEBP"
        assert "Accept" in webp.headers["vary"]
        jpeg = client.get(url)  # the phone app and chat-app previews
        assert jpeg.headers["content-type"] == "image/jpeg"
        assert jpeg.content[:2] == b"\xff\xd8"


def test_view_copy_is_smaller_than_the_photo(client, engine):
    from io import BytesIO

    from PIL import Image

    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    with Image.open(BytesIO(client.get(photo["view_url"]).content)) as view:
        assert max(view.size) <= 1280
    assert "size=view" in photo["view_url"] and "&v=" in photo["view_url"]


def test_copies_are_made_at_upload_and_removed_with_the_photo(client, engine, tmp_path):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    thumbs = tmp_path / "thumbs"
    made = {p.name for p in thumbs.iterdir()}
    pid = photo["id"]
    assert {f"photo-{pid}.webp", f"view-{pid}.webp", f"screen-{pid}.webp"} <= made
    assert any(n.startswith(f"face-{photo['faces'][0]['id']}-") for n in made)
    client.get(photo["preview_url"])  # a JPEG copy too
    assert client.delete(f"/photos/{pid}").status_code == 204
    assert not [p for p in thumbs.iterdir() if p.suffix in (".jpg", ".webp")]


def test_answers_without_their_own_rule_are_never_kept_by_a_shared_cache(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED)
    assert photo.headers["cache-control"] == "private, no-cache"
    for url in ("/health", "/access", "/live/config", "/live/pulse", "/admin/settings", "/events", "/nothing-here"):
        assert client.get(url).headers["cache-control"] == "private, no-cache", url
