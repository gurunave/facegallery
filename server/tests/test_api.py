from tests.conftest import identity, upload, variant

RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)


def test_health(client):
    assert client.get("/health").json() == {"status": "ok"}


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
