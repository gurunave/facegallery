"""Many guests at once: lists are worked out once and reused until something changes."""

from tests.conftest import identity, upload

RED, GREEN = (255, 0, 0), (0, 255, 0)
LISTS = ("/photos?limit=60&offset=0", "/persons", "/event", "/photos?limit=1&status=starred")


def test_unchanged_lists_are_not_sent_again(client, engine):
    engine.register(RED, [identity(1)])
    upload(client, RED)
    for url in LISTS:
        first = client.get(url)
        assert first.status_code == 200
        assert first.headers["cache-control"] == "private, no-cache", url
        again = client.get(url, headers={"If-None-Match": first.headers["etag"]})
        assert again.status_code == 304, url
        assert again.content == b""


def test_a_new_photo_shows_up_straight_away(client, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    upload(client, RED)
    before = client.get("/photos")
    people = client.get("/persons")
    new = upload(client, GREEN).json()
    after = client.get("/photos", headers={"If-None-Match": before.headers["etag"]})
    assert after.status_code == 200
    assert after.headers["x-total-count"] == "2"
    assert [p["id"] for p in after.json()][0] == new["id"]
    assert len(after.json()[0]["faces"]) == 1
    assert client.get("/persons", headers={"If-None-Match": people.headers["etag"]}).status_code == 200


def test_hiding_and_starring_change_the_lists_straight_away(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    assert len(client.get("/photos").json()) == 1
    assert client.get("/photos?status=starred").json() == []
    client.patch(f"/photos/{photo['id']}", json={"starred": True})
    assert len(client.get("/photos?status=starred").json()) == 1
    client.patch(f"/photos/{photo['id']}", json={"hidden": True})
    assert client.get("/photos").json() == []
    assert client.get("/persons").json() == []
    # the host still sees it when asking for hidden photos
    assert len(client.get("/photos?include_hidden=true").json()) == 1


def test_closing_the_gallery_applies_to_lists_already_worked_out(client, engine):
    engine.register(RED, [identity(1)])
    upload(client, RED)
    first = client.get("/photos")
    assert first.status_code == 200
    assert client.put("/admin/settings", json={"gallery_open": False}).status_code == 200
    assert client.get("/admin/settings").json()["gallery_open"] is False
    closed = client.get("/photos", headers={"If-None-Match": first.headers["etag"]})
    assert closed.status_code == 403


def test_faces_of_each_photo_stay_with_that_photo(client, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2), identity(3)])
    one = upload(client, RED).json()
    two = upload(client, GREEN).json()
    listed = {p["id"]: p for p in client.get("/photos").json()}
    assert [f["id"] for f in listed[one["id"]]["faces"]] == [f["id"] for f in one["faces"]]
    assert [f["id"] for f in listed[two["id"]]["faces"]] == [f["id"] for f in two["faces"]]


def test_the_same_photo_sent_twice_is_kept_once(client, engine):
    engine.register(RED, [identity(1)])
    engine.register(GREEN, [identity(2)])
    first = upload(client, RED)
    again = upload(client, RED)
    assert first.status_code == 201
    assert again.status_code == 200
    assert again.json()["id"] == first.json()["id"]
    assert client.get("/photos").headers["x-total-count"] == "1"
    assert client.get("/persons").json()[0]["photo_count"] == 1
    # a different photo is still added
    assert upload(client, GREEN).status_code == 201
    # and a deleted photo can be sent again
    client.delete(f"/photos/{first.json()['id']}")
    assert upload(client, RED).status_code == 201
    # another event keeps its own copy
    client.post("/events", json={"name": "Second"})
    assert upload(client, RED).status_code == 201
