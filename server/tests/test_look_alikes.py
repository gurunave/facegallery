"""The Merge faces page: people who may be the same person, and "not the same"."""
import numpy as np
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from tests.conftest import identity, upload

RED, GREEN, BLUE, WHITE = (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)


def alike(base: np.ndarray, seed: int, cos: float) -> np.ndarray:
    """An embedding whose cosine similarity with base is about cos."""
    other = identity(seed)
    other = other - (other @ base) * base
    other /= np.linalg.norm(other)
    v = cos * base + np.sqrt(1 - cos * cos) * other
    return (v / np.linalg.norm(v)).astype(np.float32)


def people(client, engine):
    """Asha twice (split in two, 0.4 alike), plus Bala who looks like nobody."""
    asha = identity(1)
    engine.register(RED, [asha])
    engine.register(GREEN, [alike(asha, 2, 0.4)])
    engine.register(BLUE, [identity(3)])
    a = upload(client, RED).json()["faces"][0]["person_id"]
    a2 = upload(client, GREEN).json()["faces"][0]["person_id"]
    b = upload(client, BLUE).json()["faces"][0]["person_id"]
    assert len({a, a2, b}) == 3  # 0.4 is below the 0.5 match threshold
    return a, a2, b


def test_look_alikes_suggests_the_split_person(client, engine):
    a, a2, b = people(client, engine)
    out = client.get("/admin/look-alikes").json()
    assert [(p["a"], p["b"]) for p in out["pairs"]] == [(min(a, a2), max(a, a2))]
    assert 0.35 < out["pairs"][0]["score"] < 0.45
    shown = out["people"][str(a)]
    assert shown["photo_count"] == 1 and len(shown["faces"]) == 1
    assert client.get(shown["faces"][0]).status_code == 200


def test_not_the_same_stops_the_suggestion(client, engine):
    a, a2, b = people(client, engine)
    assert client.post("/admin/look-alikes/not-same", json={"a": a, "b": a}).status_code == 400
    assert client.post("/admin/look-alikes/not-same", json={"a": a, "b": 999}).status_code == 404
    assert client.post("/admin/look-alikes/not-same", json={"a": a2, "b": a}).status_code == 204
    assert client.get("/admin/look-alikes").json()["pairs"] == []


def test_one_person_lists_everyone_most_alike_first(client, engine):
    a, a2, b = people(client, engine)
    client.post("/admin/look-alikes/not-same", json={"a": a, "b": a2})
    out = client.get(f"/admin/look-alikes?person={a}").json()
    # Asking about one person shows everyone, even pairs marked not the same.
    assert [p["b"] for p in out["pairs"]] == [a2, b]
    assert all(p["a"] == a for p in out["pairs"])
    assert client.get("/admin/look-alikes?person=999").status_code == 404


def test_merging_keeps_not_the_same(client, engine):
    a, a2, b = people(client, engine)
    client.post("/admin/look-alikes/not-same", json={"a": a2, "b": b})
    client.post(f"/persons/{a2}/merge", json={"into": a})
    # a2 is now part of a, so a and b stay "not the same".
    out = client.get(f"/admin/look-alikes?person={b}").json()
    assert [p["b"] for p in out["pairs"]] == [a]
    assert client.get("/admin/look-alikes").json()["pairs"] == []


def test_look_alikes_are_per_event(client, engine):
    a, a2, b = people(client, engine)
    client.post("/events", json={"name": "Second"})
    assert client.get("/admin/look-alikes").json() == {"people": {}, "pairs": []}


def test_look_alikes_need_the_admin_pin(tmp_path, engine):
    app = create_app(Settings(data_dir=tmp_path, admin_pin="2468"), engine=engine)
    with TestClient(app) as c:
        assert c.get("/admin/look-alikes").status_code == 401
        assert c.post("/admin/look-alikes/not-same", json={"a": 1, "b": 2}).status_code == 401
        assert c.get("/admin/look-alikes", headers={"X-Admin-Pin": "2468"}).status_code == 200
