"""Sharing outside the party Wi-Fi: the public address, shared photo links and QR codes."""
from tests.conftest import identity
from tests.test_live_gallery_extras import BLUE, PIN, RED, configure, pinned, post  # noqa: F401


def test_public_address_is_saved_cleaned_and_given_to_guests(pinned):
    assert pinned.get("/access").json()["public_url"] == ""
    saved = configure(pinned, public_url="  https://party.example.com/  ")
    assert saved["public_url"] == "https://party.example.com"
    assert pinned.get("/access").json()["public_url"] == "https://party.example.com"
    configure(pinned, public_url="")
    assert pinned.get("/access").json()["public_url"] == ""


def test_public_address_must_be_a_web_address(pinned):
    for bad in ("party.example.com", "javascript:alert(1)", "https://a b.com", "https://x.com/?q=1"):
        r = pinned.put("/admin/settings", json={"public_url": bad}, headers=PIN)
        assert r.status_code == 422, bad


def test_shared_photo_link_gets_a_preview_for_an_open_gallery_only(pinned, engine):
    engine.register(RED, [identity(1)])
    photo = post(pinned, RED)
    configure(pinned, public_url="https://party.example.com")
    page = pinned.get(f"/?photo={photo['id']}")
    assert page.status_code == 200
    assert f'og:image" content="https://party.example.com/photos/{photo["id"]}/preview?v=' in page.text
    # Plain gallery and unknown photos: no preview.
    assert "og:image" not in pinned.get("/").text
    assert "og:image" not in pinned.get("/?photo=9999").text
    # A hidden photo or a PIN-locked gallery never leaks a preview.
    pinned.patch(f"/photos/{photo['id']}", json={"hidden": True}, headers=PIN)
    assert "og:image" not in pinned.get(f"/?photo={photo['id']}").text
    pinned.patch(f"/photos/{photo['id']}", json={"hidden": False}, headers=PIN)
    configure(pinned, gallery_pin="1234")
    assert "og:image" not in pinned.get(f"/?photo={photo['id']}").text


def test_qr_code_can_point_at_people_and_the_public_address(pinned):
    plain = pinned.get("/gallery-qr.svg")
    people = pinned.get("/gallery-qr.svg?event=1&person=3&person=4")
    assert plain.status_code == people.status_code == 200
    assert plain.content != people.content
    configure(pinned, public_url="https://party.example.com")
    assert pinned.get("/gallery-qr.svg").content != plain.content
