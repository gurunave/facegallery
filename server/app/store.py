"""SQLite metadata plus image files on disk."""
import sqlite3
import threading
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

from .grouping import normalise

SCHEMA = """
CREATE TABLE IF NOT EXISTS photos (
    id INTEGER PRIMARY KEY,
    filename TEXT NOT NULL,
    original_name TEXT,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS persons (
    id INTEGER PRIMARY KEY,
    name TEXT,
    embedding_sum BLOB NOT NULL,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS faces (
    id INTEGER PRIMARY KEY,
    photo_id INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
    person_id INTEGER NOT NULL REFERENCES persons(id),
    x1 REAL NOT NULL, y1 REAL NOT NULL, x2 REAL NOT NULL, y2 REAL NOT NULL,
    score REAL NOT NULL,
    embedding BLOB NOT NULL
);
CREATE INDEX IF NOT EXISTS faces_person ON faces(person_id);
CREATE INDEX IF NOT EXISTS faces_photo ON faces(photo_id);
-- Next id per table, so ids are never reused after deletes: browsers and the
-- app cache images by URL, and /photos/5/preview must never mean a new photo.
CREATE TABLE IF NOT EXISTS sequences (
    name TEXT PRIMARY KEY,
    next INTEGER NOT NULL
);
"""


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _blob(v: np.ndarray) -> bytes:
    return np.asarray(v, dtype=np.float32).tobytes()


def _vec(b: bytes) -> np.ndarray:
    return np.frombuffer(b, dtype=np.float32)


class Store:
    def __init__(self, data_dir: Path):
        self.data_dir = Path(data_dir)
        self.photo_dir = self.data_dir / "photos"
        self.thumb_dir = self.data_dir / "thumbs"
        self.photo_dir.mkdir(parents=True, exist_ok=True)
        self.thumb_dir.mkdir(parents=True, exist_ok=True)
        self.db_path = self.data_dir / "facegallery.db"
        # Requests run on a thread pool: each thread gets its own connection,
        # since one SQLite connection must not be used by two threads at once.
        self._local = threading.local()
        self.db.execute("PRAGMA journal_mode = WAL")  # readers don't wait for a writer
        self.db.executescript(SCHEMA)
        # One writer at a time keeps face grouping consistent between uploads.
        self.lock = threading.RLock()

    @property
    def db(self) -> sqlite3.Connection:
        conn = getattr(self._local, "conn", None)
        if conn is None:
            conn = sqlite3.connect(self.db_path, timeout=30)
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA foreign_keys = ON")
            self._local.conn = conn
        return conn

    def _next_id(self, table: str) -> int:
        """An id never used before in table (callers hold the lock)."""
        row = self.db.execute("SELECT next FROM sequences WHERE name = ?", (table,)).fetchone()
        top = self.db.execute(f"SELECT COALESCE(MAX(id), 0) FROM {table}").fetchone()[0]
        new_id = max(top + 1, row["next"] if row else 1)
        self.db.execute(
            "INSERT INTO sequences (name, next) VALUES (?, ?) "
            "ON CONFLICT(name) DO UPDATE SET next = excluded.next",
            (table, new_id + 1),
        )
        return new_id

    # ---- persons -------------------------------------------------------
    def centroids(self) -> tuple[list[int], np.ndarray]:
        rows = self.db.execute("SELECT id, embedding_sum FROM persons").fetchall()
        if not rows:
            return [], np.zeros((0, 0), dtype=np.float32)
        return [r["id"] for r in rows], normalise(np.stack([_vec(r["embedding_sum"]) for r in rows]))

    def create_person(self, embedding: np.ndarray) -> int:
        person_id = self._next_id("persons")
        self.db.execute(
            "INSERT INTO persons (id, embedding_sum, created_at) VALUES (?, ?, ?)",
            (person_id, _blob(embedding), _now()),
        )
        return person_id

    def add_to_person(self, person_id: int, embedding: np.ndarray) -> None:
        row = self.db.execute("SELECT embedding_sum FROM persons WHERE id = ?", (person_id,)).fetchone()
        self.db.execute(
            "UPDATE persons SET embedding_sum = ? WHERE id = ?",
            (_blob(_vec(row["embedding_sum"]) + embedding), person_id),
        )

    def list_persons(self) -> list[sqlite3.Row]:
        return self.db.execute(
            """
            SELECT p.id, p.name, p.created_at,
                   COUNT(f.id) AS face_count,
                   COUNT(DISTINCT f.photo_id) AS photo_count,
                   (SELECT f2.id FROM faces f2 WHERE f2.person_id = p.id
                    ORDER BY f2.score DESC LIMIT 1) AS cover_face_id
            FROM persons p JOIN faces f ON f.person_id = p.id
            GROUP BY p.id
            ORDER BY photo_count DESC, p.id
            """
        ).fetchall()

    def get_person(self, person_id: int) -> sqlite3.Row | None:
        return next((p for p in self.list_persons() if p["id"] == person_id), None)

    def photo_ids_for_person(self, person_id: int) -> list[int]:
        rows = self.db.execute(
            "SELECT DISTINCT photo_id FROM faces WHERE person_id = ? ORDER BY photo_id", (person_id,)
        ).fetchall()
        return [r["photo_id"] for r in rows]

    def rename_person(self, person_id: int, name: str | None) -> None:
        self.db.execute("UPDATE persons SET name = ? WHERE id = ?", (name, person_id))
        self.db.commit()

    # ---- photos --------------------------------------------------------
    def add_photo(self, filename: str, original_name: str | None, width: int, height: int) -> int:
        photo_id = self._next_id("photos")
        self.db.execute(
            "INSERT INTO photos (id, filename, original_name, width, height, created_at) VALUES (?, ?, ?, ?, ?, ?)",
            (photo_id, filename, original_name, width, height, _now()),
        )
        return photo_id

    def add_face(self, photo_id: int, person_id: int, bbox, score: float, embedding: np.ndarray) -> int:
        face_id = self._next_id("faces")
        self.db.execute(
            "INSERT INTO faces (id, photo_id, person_id, x1, y1, x2, y2, score, embedding)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (face_id, photo_id, person_id, *bbox, score, _blob(embedding)),
        )
        return face_id

    def get_photo(self, photo_id: int) -> sqlite3.Row | None:
        return self.db.execute("SELECT * FROM photos WHERE id = ?", (photo_id,)).fetchone()

    def list_photos(self, limit: int, offset: int, person_ids: list[int] | None = None) -> list[sqlite3.Row]:
        """Newest first. With person_ids, only photos that include every one of those people."""
        where, params = self._person_filter(person_ids)
        return self.db.execute(
            f"SELECT p.* FROM photos p {where} ORDER BY p.id DESC LIMIT ? OFFSET ?", (*params, limit, offset)
        ).fetchall()

    def count_photos(self, person_ids: list[int] | None = None) -> int:
        where, params = self._person_filter(person_ids)
        return self.db.execute(f"SELECT COUNT(*) FROM photos p {where}", params).fetchone()[0]

    @staticmethod
    def _person_filter(person_ids: list[int] | None) -> tuple[str, tuple]:
        ids = sorted(set(person_ids or []))
        if not ids:
            return "", ()
        marks = ",".join("?" * len(ids))
        return (
            f"""WHERE (SELECT COUNT(DISTINCT f.person_id) FROM faces f
                       WHERE f.photo_id = p.id AND f.person_id IN ({marks})) = ?""",
            (*ids, len(ids)),
        )

    def faces_for_photo(self, photo_id: int) -> list[sqlite3.Row]:
        return self.db.execute(
            "SELECT id, person_id, x1, y1, x2, y2, score FROM faces WHERE photo_id = ? ORDER BY x1", (photo_id,)
        ).fetchall()

    def get_face(self, face_id: int) -> sqlite3.Row | None:
        return self.db.execute(
            "SELECT f.*, p.filename FROM faces f JOIN photos p ON p.id = f.photo_id WHERE f.id = ?", (face_id,)
        ).fetchone()

    def delete_photo(self, photo_id: int) -> str | None:
        """Delete a photo and its faces, and take those faces out of their people.

        Returns the image filename so the caller can remove the files.
        """
        photo = self.get_photo(photo_id)
        if photo is None:
            return None
        faces = self.db.execute(
            "SELECT id, person_id, embedding FROM faces WHERE photo_id = ?", (photo_id,)
        ).fetchall()
        for f in faces:
            row = self.db.execute("SELECT embedding_sum FROM persons WHERE id = ?", (f["person_id"],)).fetchone()
            self.db.execute(
                "UPDATE persons SET embedding_sum = ? WHERE id = ?",
                (_blob(_vec(row["embedding_sum"]) - _vec(f["embedding"])), f["person_id"]),
            )
            (self.thumb_dir / f"{f['id']}.jpg").unlink(missing_ok=True)
        self.db.execute("DELETE FROM faces WHERE photo_id = ?", (photo_id,))
        self.db.execute("DELETE FROM photos WHERE id = ?", (photo_id,))
        # People left without any face are removed.
        self.db.execute("DELETE FROM persons WHERE id NOT IN (SELECT DISTINCT person_id FROM faces)")
        self.db.commit()
        return photo["filename"]
