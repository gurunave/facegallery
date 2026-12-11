from tests.conftest import identity, upload, variant

RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)


def test_health(client):
    assert client.get("/health").json() == {"status": "ok", "pin_required": False}


def test_photos_of_same_person_are_grouped(client, engine):
    alice, bob = identity(1), identity(2)
    engine.register(RED, [variant(alice, 10)])
    engine.register(GREEN, [variant(alice, 11), variant(bob, 12)])
    engine.register(BLUE, [variant(bob, 13)])

    p1 = upload(client, RED).json()
    p2 = upload(client, GREEN).json()
    p3 = upload(client, BLUE).json()
    alice_id = p1["faces"][0]["person_id"]
    bob_id = p3["faces"][0]["person_id"]
    assert alice_id != bob_id
    assert sorted(f["person_id"] for f in p2["faces"]) == sorted([alice_id, bob_id])

    persons = {p["id"]: p for p in client.get("/persons").json()}
    assert persons[alice_id]["photo_count"] == 2
    assert persons[bob_id]["photo_count"] == 2

    detail = client.get(f"/persons/{alice_id}").json()
    assert {p["id"] for p in detail["photos"]} == {p1["id"], p2["id"]}

    # the admin page sorts by when each person was last seen
    assert persons[alice_id]["latest_photo_id"] == p2["id"]
    assert persons[bob_id]["latest_photo_id"] == p3["id"]


def test_photo_without_faces_is_kept(client):
    r = upload(client, WHITE)
    assert r.status_code == 201
    assert r.json()["faces"] == []
    assert client.get("/persons").json() == []
    assert len(client.get("/photos").json()) == 1


def test_low_score_faces_are_ignored(client, engine):
    engine.register(RED, [identity(1)], score=0.3)
    assert upload(client, RED).json()["faces"] == []


def test_image_and_thumbnail_are_served(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    img = client.get(photo["url"])
    assert img.status_code == 200 and img.headers["content-type"] == "image/jpeg"
    thumb = client.get(photo["faces"][0]["thumb_url"])
    assert thumb.status_code == 200 and thumb.content[:2] == b"\xff\xd8"


def test_rename_person(client, engine):
    engine.register(RED, [identity(1)])
    pid = upload(client, RED).json()["faces"][0]["person_id"]
    r = client.patch(f"/persons/{pid}", json={"name": "  Alice "})
    assert r.json()["name"] == "Alice"
    assert client.patch(f"/persons/{pid}", json={"name": ""}).json()["name"] is None


def test_delete_photo_removes_empty_person(client, engine):
    alice = identity(1)
    engine.register(RED, [variant(alice, 1)])
    engine.register(GREEN, [variant(alice, 2), identity(2)])
    p1 = upload(client, RED).json()
    p2 = upload(client, GREEN).json()
    assert len(client.get("/persons").json()) == 2

    assert client.delete(f"/photos/{p2['id']}").status_code == 204
    persons = client.get("/persons").json()
    assert [p["id"] for p in persons] == [p1["faces"][0]["person_id"]]
    assert persons[0]["photo_count"] == 1
    assert client.get(f"/photos/{p2['id']}").status_code == 404


def test_rejects_non_image(client):
    r = client.post("/photos", files={"file": ("x.txt", b"hello", "text/plain")})
    assert r.status_code == 400


def test_unknown_ids_are_404(client):
    assert client.get("/photos/99").status_code == 404
    assert client.get("/persons/99").status_code == 404
    assert client.get("/faces/99/thumb").status_code == 404


def test_filter_photos_by_people(client, engine):
    alice, bob, cara = identity(1), identity(2), identity(3)
    engine.register(RED, [variant(alice, 1)])
    engine.register(GREEN, [variant(alice, 2), variant(bob, 3)])
    engine.register(BLUE, [variant(bob, 4), variant(cara, 5)])
    p_red = upload(client, RED).json()
    p_green = upload(client, GREEN).json()
    p_blue = upload(client, BLUE).json()
    a = p_red["faces"][0]["person_id"]
    b = next(f["person_id"] for f in p_green["faces"] if f["person_id"] != a)

    def ids(query):
        r = client.get(f"/photos{query}")
        return [p["id"] for p in r.json()], int(r.headers["x-total-count"])

    assert ids("") == ([p_blue["id"], p_green["id"], p_red["id"]], 3)
    assert ids(f"?person={a}") == ([p_green["id"], p_red["id"]], 2)
    assert ids(f"?person={b}") == ([p_blue["id"], p_green["id"]], 2)
    # Several people: only photos with all of them.
    assert ids(f"?person={a}&person={b}") == ([p_green["id"]], 1)
    assert ids(f"?person={a}&person=999") == ([], 0)


def test_photo_download_is_an_attachment(client, engine):
    engine.register(RED, [identity(1)])
    photo = upload(client, RED).json()
    assert "content-disposition" not in client.get(photo["url"]).headers
    r = client.get(photo["url"] + "&download=true")
    assert r.headers["content-disposition"] == f'attachment; filename="face-gallery-{photo["id"]}.jpg"'


def test_gallery_page_and_assets_are_served(client):
    page = client.get("/")
    assert page.status_code == 200
    assert page.headers["content-type"].startswith("text/html")
    assert "/static/gallery.js" in page.text
    for asset in ("/static/gallery.js", "/static/gallery.css", "/static/fonts/Figtree.woff2"):
        assert client.get(asset).status_code == 200, asset


def test_photo_preview_is_small_and_removed_with_photo(client, engine):
    from io import BytesIO

    from PIL import Image

    photo = upload(client, RED).json()
    r = client.get(f"/photos/{photo['id']}/preview")
    assert r.status_code == 200
    assert r.headers["content-type"] == "image/jpeg"
    assert max(Image.open(BytesIO(r.content)).size) <= 720
    assert client.delete(f"/photos/{photo['id']}").status_code == 204
    assert client.get(f"/photos/{photo['id']}/preview").status_code == 404


def test_delete_person_removes_every_photo_they_are_in(client, engine):
    alice, bob, cara = identity(1), identity(2), identity(3)
    engine.register(RED, [variant(alice, 1)])
    engine.register(GREEN, [variant(alice, 2), variant(bob, 3)])
    engine.register(BLUE, [variant(bob, 4), variant(cara, 5)])
    p1 = upload(client, RED).json()
    p2 = upload(client, GREEN).json()
    p3 = upload(client, BLUE).json()
    alice_id = p1["faces"][0]["person_id"]
    bob_id = next(f["person_id"] for f in p3["faces"] if f["person_id"] != alice_id and f["bbox"][0] < 40)

    assert client.delete(f"/persons/{alice_id}").status_code == 204
    assert client.get(f"/persons/{alice_id}").status_code == 404
    assert [p["id"] for p in client.get("/photos").json()] == [p3["id"]]
    for p in (p1, p2):
        assert client.get(f"/photos/{p['id']}/image").status_code == 404
    # Bob loses the group photo with Alice but keeps his other one.
    persons = {p["id"]: p for p in client.get("/persons").json()}
    assert persons[bob_id]["photo_count"] == 1
    assert len(persons) == 2
    assert client.delete(f"/persons/{alice_id}").status_code == 404


def test_ids_are_never_reused_after_deletes(client, engine):
    engine.register(RED, [identity(1)])
    first = upload(client, RED).json()
    assert client.delete(f"/persons/{first['faces'][0]['person_id']}").status_code == 204
    again = upload(client, RED).json()
    assert again["id"] > first["id"]
    assert again["faces"][0]["id"] > first["faces"][0]["id"]
    assert again["faces"][0]["person_id"] > first["faces"][0]["person_id"]
