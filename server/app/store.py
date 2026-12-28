"""SQLite metadata plus image files on disk."""
import json
import secrets
import shutil
import sqlite3
import threading
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

from .grouping import normalise

DEFAULT_EVENT_NAME = "My event"

TABLES = """
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS photos (
    id INTEGER PRIMARY KEY,
    event_id INTEGER REFERENCES events(id),
    filename TEXT NOT NULL,
    original_name TEXT,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    created_at TEXT NOT NULL,
    hidden INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS persons (
    id INTEGER PRIMARY KEY,
    event_id INTEGER REFERENCES events(id),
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
-- Next id per table, so ids are never reused after deletes: browsers and the
-- app cache images by URL, and /photos/5/preview must never mean a new photo.
CREATE TABLE IF NOT EXISTS sequences (
    name TEXT PRIMARY KEY,
    next INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
-- Names guests typed for their own face, waiting for an admin to approve them.
CREATE TABLE IF NOT EXISTS name_suggestions (
    id INTEGER PRIMARY KEY,
    person_id INTEGER NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (person_id, name)
);
-- Pairs of people the host said are not the same person, so the Merge faces
-- page stops suggesting them. a < b.
CREATE TABLE IF NOT EXISTS not_same (
    a INTEGER NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
    b INTEGER NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
    PRIMARY KEY (a, b)
);
-- Team members' phones: the app asks for access with a name and phone number, the
-- admin approves it, and the phone then uploads with its own secret key.
CREATE TABLE IF NOT EXISTS devices (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    phone TEXT NOT NULL,
    code TEXT NOT NULL,
    token_hash TEXT NOT NULL UNIQUE,
    created_at TEXT NOT NULL,
    approved_at TEXT,
    last_seen TEXT
);
"""

INDEXES = """
CREATE INDEX IF NOT EXISTS faces_person ON faces(person_id);
CREATE INDEX IF NOT EXISTS faces_photo ON faces(photo_id);
CREATE INDEX IF NOT EXISTS photos_event ON photos(event_id);
CREATE INDEX IF NOT EXISTS photos_hash ON photos(event_id, sha256);
CREATE INDEX IF NOT EXISTS persons_event ON persons(event_id);
"""


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _blob(v: np.ndarray) -> bytes:
    return np.asarray(v, dtype=np.float32).tobytes()


class _Conn(sqlite3.Connection):
    """A connection that tells its store about every saved change."""

    store = None

    def commit(self) -> None:
        super().commit()
        if self.store is not None:
            self.store.version += 1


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
        # Goes up with every saved change, so answers worked out once can be reused until then.
        self.version = 0
        self._config: dict | None = None
        # One writer at a time keeps face grouping consistent between uploads.
        self.lock = threading.RLock()
        self.db.execute("PRAGMA journal_mode = WAL")  # readers don't wait for a writer
        self.db.executescript(TABLES)
        self._migrate()
        self.db.executescript(INDEXES)

    @property
    def db(self) -> sqlite3.Connection:
        conn = getattr(self._local, "conn", None)
        if conn is None:
            conn = sqlite3.connect(self.db_path, timeout=30, factory=_Conn)
            conn.store = self
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA foreign_keys = ON")
            self._local.conn = conn
        return conn

    def _migrate(self) -> None:
        """Bring databases from earlier versions up to date."""

        def columns(table):
            return {r["name"] for r in self.db.execute(f"PRAGMA table_info({table})")}

        if "event_id" not in columns("photos"):
            self.db.execute("ALTER TABLE photos ADD COLUMN event_id INTEGER REFERENCES events(id)")
        if "hidden" not in columns("photos"):
            self.db.execute("ALTER TABLE photos ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0")
        if "pending" not in columns("photos"):
            self.db.execute("ALTER TABLE photos ADD COLUMN pending INTEGER NOT NULL DEFAULT 0")
        if "starred" not in columns("photos"):
            self.db.execute("ALTER TABLE photos ADD COLUMN starred INTEGER NOT NULL DEFAULT 0")
        if "device_id" not in columns("photos"):  # which team phone uploaded it
            self.db.execute("ALTER TABLE photos ADD COLUMN device_id INTEGER")
        if "sha256" not in columns("photos"):  # fingerprint of the uploaded file, to spot a photo sent twice
            self.db.execute("ALTER TABLE photos ADD COLUMN sha256 TEXT")
        if "event_id" not in columns("persons"):
            self.db.execute("ALTER TABLE persons ADD COLUMN event_id INTEGER REFERENCES events(id)")
        with self.lock:
            event_id = self.active_event_id()  # creates the first event when there is none
            # Photos and people from before events existed join the current event.
            self.db.execute("UPDATE photos SET event_id = ? WHERE event_id IS NULL", (event_id,))
            self.db.execute("UPDATE persons SET event_id = ? WHERE event_id IS NULL", (event_id,))
            self.db.commit()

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

    # ---- settings changed from the admin page ----------------------------
    def _setting(self, key: str) -> str | None:
        row = self.db.execute("SELECT value FROM settings WHERE key = ?", (key,)).fetchone()
        return row["value"] if row else None

    def _put_setting(self, key: str, value: str) -> None:
        self.db.execute(
            "INSERT INTO settings (key, value) VALUES (?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            (key, value),
        )
        self.db.commit()

    def get_config(self) -> dict:
        """The admin settings. Read on every request, so kept in memory: the same dict comes
        back until they are saved again (don't change it)."""
        config = self._config
        if config is None:
            raw = self._setting("admin_config")
            config = self._config = json.loads(raw) if raw else {}
        return config

    def set_config(self, config: dict) -> None:
        self._put_setting("admin_config", json.dumps(config))
        self._config = None

    def admin_pin(self, from_settings: str) -> str:
        """The admin PIN: the one set on the admin page, unless ADMIN_PIN in the server's
        settings was changed after that (then that one counts again)."""
        raw = self._setting("admin_pin")
        if raw:
            saved = json.loads(raw)
            if saved.get("settings_then") == from_settings:
                return saved["pin"]
        return from_settings

    def set_admin_pin(self, pin: str, from_settings: str) -> None:
        self._put_setting("admin_pin", json.dumps({"pin": pin, "settings_then": from_settings}))

    def secret(self) -> bytes:
        """A random key made once per server, for signing access cookies."""
        with self.lock:
            value = self._setting("secret")
            if value is None:
                value = secrets.token_hex(32)
                self._put_setting("secret", value)
            return bytes.fromhex(value)

    def stats(self) -> dict:
        one = lambda sql: self.db.execute(sql).fetchone()[0]
        size = sum(f.stat().st_size for f in self.data_dir.rglob("*") if f.is_file())
        disk = shutil.disk_usage(self.data_dir)
        return {
            "photos": one("SELECT COUNT(*) FROM photos"),
            "hidden": one("SELECT COUNT(*) FROM photos WHERE hidden = 1 AND pending = 0"),
            "pending": one("SELECT COUNT(*) FROM photos WHERE pending = 1"),
            "starred": one("SELECT COUNT(*) FROM photos WHERE starred = 1"),
            "name_suggestions": one("SELECT COUNT(*) FROM name_suggestions"),
            "team_requests": one("SELECT COUNT(*) FROM devices WHERE approved_at IS NULL"),
            "people": one("SELECT COUNT(DISTINCT person_id) FROM faces"),
            "events": one("SELECT COUNT(*) FROM events"),
            "last_upload": one("SELECT MAX(created_at) FROM photos"),
            "data_bytes": size,
            "disk_free_bytes": disk.free,
            "disk_total_bytes": disk.total,
        }

    # ---- events --------------------------------------------------------
    def active_event_id(self) -> int:
        """The event new photos go to. Creates one if there is none."""
        row = self.db.execute("SELECT value FROM settings WHERE key = 'active_event'").fetchone()
        if row is not None and self.get_event(int(row["value"])) is not None:
            return int(row["value"])
        with self.lock:
            latest = self.db.execute("SELECT id FROM events ORDER BY id DESC LIMIT 1").fetchone()
            event_id = latest["id"] if latest else self.create_event(DEFAULT_EVENT_NAME, activate=False)
            self.set_active_event(event_id)
            return event_id

    def set_active_event(self, event_id: int) -> None:
        self.db.execute(
            "INSERT INTO settings (key, value) VALUES ('active_event', ?) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            (str(event_id),),
        )
        self.db.commit()

    def create_event(self, name: str, activate: bool = True) -> int:
        with self.lock:
            event_id = self._next_id("events")
            self.db.execute(
                "INSERT INTO events (id, name, created_at) VALUES (?, ?, ?)", (event_id, name, _now())
            )
            self.db.commit()
            if activate:
                self.set_active_event(event_id)
            return event_id

    def get_event(self, event_id: int) -> sqlite3.Row | None:
        return self.db.execute("SELECT * FROM events WHERE id = ?", (event_id,)).fetchone()

    def list_events(self) -> list[sqlite3.Row]:
        return self.db.execute(
            """
            SELECT e.id, e.name, e.created_at,
                   (SELECT COUNT(*) FROM photos p WHERE p.event_id = e.id) AS photo_count,
                   (SELECT COUNT(*) FROM persons s WHERE s.event_id = e.id) AS person_count
            FROM events e ORDER BY e.id DESC
            """
        ).fetchall()

    def rename_event(self, event_id: int, name: str) -> None:
        self.db.execute("UPDATE events SET name = ? WHERE id = ?", (name, event_id))
        self.db.commit()

    def delete_event(self, event_id: int) -> list[tuple[int, str]]:
        """Delete an event with all its photos and people.

        Returns (photo id, filename) pairs so the caller can remove the files.
        """
        with self.lock:
            photos = self.db.execute(
                "SELECT id, filename FROM photos WHERE event_id = ?", (event_id,)
            ).fetchall()
            face_ids = self.db.execute(
                "SELECT f.id FROM faces f JOIN photos p ON p.id = f.photo_id WHERE p.event_id = ?",
                (event_id,),
            ).fetchall()
            self.db.execute(
                "DELETE FROM faces WHERE photo_id IN (SELECT id FROM photos WHERE event_id = ?)", (event_id,)
            )
            self.db.execute("DELETE FROM photos WHERE event_id = ?", (event_id,))
            self.db.execute("DELETE FROM persons WHERE event_id = ?", (event_id,))
            self.db.execute("DELETE FROM events WHERE id = ?", (event_id,))
            self.db.commit()
            for f in face_ids:
                (self.thumb_dir / f"{f['id']}.jpg").unlink(missing_ok=True)
            self.active_event_id()  # picks another event, or starts a fresh one
            return [(p["id"], p["filename"]) for p in photos]

    def clear_all(self) -> list[tuple[int, str]]:
        """Delete every event, photo and person, and start one empty event."""
        with self.lock:
            photos = []
            for event in self.list_events():
                photos += self.delete_event(event["id"])
            # delete_event started a fresh event after the last one went; drop
            # it too, so the new empty event is the only one left.
            for event in self.list_events():
                self.db.execute("DELETE FROM events WHERE id = ?", (event["id"],))
            self.db.execute("DELETE FROM settings WHERE key = 'active_event'")
            self.db.commit()
            for path in self.thumb_dir.iterdir():
                if path.suffix in (".jpg", ".webp"):
                    path.unlink(missing_ok=True)
            self.active_event_id()
            return photos

    # ---- team phones ----------------------------------------------------
    def add_device(self, name: str, phone: str, code: str, token_hash: str) -> int:
        with self.lock:
            device_id = self._next_id("devices")
            self.db.execute(
                "INSERT INTO devices (id, name, phone, code, token_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                (device_id, name, phone, code, token_hash, _now()),
            )
            self.db.commit()
            return device_id

    def device_by_token(self, token_hash: str) -> sqlite3.Row | None:
        return self.db.execute("SELECT * FROM devices WHERE token_hash = ?", (token_hash,)).fetchone()

    def list_devices(self) -> list[sqlite3.Row]:
        """Waiting requests first (newest first), then approved phones."""
        return self.db.execute(
            """
            SELECT d.*, (SELECT COUNT(*) FROM photos p WHERE p.device_id = d.id) AS photo_count
            FROM devices d
            ORDER BY d.approved_at IS NOT NULL, d.id DESC
            """
        ).fetchall()

    def count_waiting_devices(self) -> int:
        return self.db.execute("SELECT COUNT(*) FROM devices WHERE approved_at IS NULL").fetchone()[0]

    def approve_device(self, device_id: int) -> bool:
        with self.lock:
            cur = self.db.execute(
                "UPDATE devices SET approved_at = COALESCE(approved_at, ?) WHERE id = ?", (_now(), device_id)
            )
            self.db.commit()
            return cur.rowcount > 0

    def delete_device(self, device_id: int) -> bool:
        """Forget a phone and its owner's details. Their photos stay, without a name."""
        with self.lock:
            self.db.execute("UPDATE photos SET device_id = NULL WHERE device_id = ?", (device_id,))
            cur = self.db.execute("DELETE FROM devices WHERE id = ?", (device_id,))
            self.db.commit()
            return cur.rowcount > 0

    def touch_device(self, device_id: int) -> None:
        self.db.execute("UPDATE devices SET last_seen = ? WHERE id = ?", (_now(), device_id))
        self.db.commit()

    # ---- persons -------------------------------------------------------
    def centroids(self, event_id: int) -> tuple[list[int], np.ndarray]:
        rows = self.db.execute(
            "SELECT id, embedding_sum FROM persons WHERE event_id = ?", (event_id,)
        ).fetchall()
        if not rows:
            return [], np.zeros((0, 0), dtype=np.float32)
        return [r["id"] for r in rows], normalise(np.stack([_vec(r["embedding_sum"]) for r in rows]))

    def create_person(self, embedding: np.ndarray, event_id: int) -> int:
        person_id = self._next_id("persons")
        self.db.execute(
            "INSERT INTO persons (id, event_id, embedding_sum, created_at) VALUES (?, ?, ?, ?)",
            (person_id, event_id, _blob(embedding), _now()),
        )
        return person_id

    def _add_embedding(self, person_id: int, embedding: np.ndarray, sign: int = 1) -> None:
        row = self.db.execute("SELECT embedding_sum FROM persons WHERE id = ?", (person_id,)).fetchone()
        self.db.execute(
            "UPDATE persons SET embedding_sum = ? WHERE id = ?",
            (_blob(_vec(row["embedding_sum"]) + sign * embedding), person_id),
        )

    def add_to_person(self, person_id: int, embedding: np.ndarray) -> None:
        self._add_embedding(person_id, embedding)

    def list_persons(
        self, event_id: int | None = None, include_hidden: bool = False, person_id: int | None = None
    ) -> list[sqlite3.Row]:
        """People with at least one photo, most photographed first.

        Without include_hidden, hidden photos don't count, and people seen only
        in hidden photos are left out.
        """
        conds, params = [], []
        if event_id is not None:
            conds.append("p.event_id = ?")
            params.append(event_id)
        if person_id is not None:
            conds.append("p.id = ?")
            params.append(person_id)
        where = f"WHERE {' AND '.join(conds)}" if conds else ""
        visible = "" if include_hidden else "AND ph.hidden = 0"
        visible2 = "" if include_hidden else "AND ph2.hidden = 0"
        return self.db.execute(
            f"""
            SELECT p.id, p.name, p.event_id, p.created_at,
                   COUNT(f.id) AS face_count,
                   COUNT(DISTINCT f.photo_id) AS photo_count,
                   MAX(f.photo_id) AS latest_photo_id,
                   (SELECT f2.id FROM faces f2 JOIN photos ph2 ON ph2.id = f2.photo_id
                    WHERE f2.person_id = p.id {visible2}
                    ORDER BY f2.score DESC, f2.id LIMIT 1) AS cover_face_id,
                   (SELECT ph2.filename FROM faces f2 JOIN photos ph2 ON ph2.id = f2.photo_id
                    WHERE f2.person_id = p.id {visible2}
                    ORDER BY f2.score DESC, f2.id LIMIT 1) AS cover_filename
            FROM persons p
            JOIN faces f ON f.person_id = p.id
            JOIN photos ph ON ph.id = f.photo_id {visible}
            {where}
            GROUP BY p.id
            ORDER BY photo_count DESC, p.id
            """,
            params,
        ).fetchall()

    def get_person(self, person_id: int, include_hidden: bool = True) -> sqlite3.Row | None:
        rows = self.list_persons(include_hidden=include_hidden, person_id=person_id)
        return rows[0] if rows else None

    def person_event(self, person_id: int) -> int | None:
        row = self.db.execute("SELECT event_id FROM persons WHERE id = ?", (person_id,)).fetchone()
        return row["event_id"] if row else None

    def photo_ids_for_person(self, person_id: int) -> list[int]:
        rows = self.db.execute(
            "SELECT DISTINCT photo_id FROM faces WHERE person_id = ? ORDER BY photo_id", (person_id,)
        ).fetchall()
        return [r["photo_id"] for r in rows]

    def rename_person(self, person_id: int, name: str | None) -> None:
        self.db.execute("UPDATE persons SET name = ? WHERE id = ?", (name, person_id))
        if name:  # named by the host: guests' suggestions are settled
            self.db.execute("DELETE FROM name_suggestions WHERE person_id = ?", (person_id,))
        self.db.commit()

    # ---- names guests suggest -------------------------------------------
    def suggest_name(self, person_id: int, name: str) -> None:
        with self.lock:
            self.db.execute(
                "INSERT OR IGNORE INTO name_suggestions (person_id, name, created_at) VALUES (?, ?, ?)",
                (person_id, name, _now()),
            )
            self.db.commit()

    def count_name_suggestions(self, person_id: int) -> int:
        return self.db.execute(
            "SELECT COUNT(*) FROM name_suggestions WHERE person_id = ?", (person_id,)
        ).fetchone()[0]

    def list_name_suggestions(self) -> list[sqlite3.Row]:
        return self.db.execute(
            "SELECT s.id, s.person_id, s.name, s.created_at, pe.name AS current_name, pe.event_id"
            " FROM name_suggestions s JOIN persons pe ON pe.id = s.person_id ORDER BY s.id"
        ).fetchall()

    def get_name_suggestion(self, suggestion_id: int) -> sqlite3.Row | None:
        return self.db.execute("SELECT * FROM name_suggestions WHERE id = ?", (suggestion_id,)).fetchone()

    def approve_name_suggestion(self, suggestion_id: int) -> int | None:
        """Names the person and drops every suggestion for them. Returns the person id."""
        with self.lock:
            row = self.get_name_suggestion(suggestion_id)
            if row is None:
                return None
            self.db.execute("UPDATE persons SET name = ? WHERE id = ?", (row["name"], row["person_id"]))
            self.db.execute("DELETE FROM name_suggestions WHERE person_id = ?", (row["person_id"],))
            self.db.commit()
            return row["person_id"]

    def delete_name_suggestion(self, suggestion_id: int) -> bool:
        cur = self.db.execute("DELETE FROM name_suggestions WHERE id = ?", (suggestion_id,))
        self.db.commit()
        return cur.rowcount > 0

    def merge_persons(self, source_id: int, target_id: int) -> None:
        """Move all of source's faces to target. Target keeps its name, or takes source's if it has none."""
        with self.lock:
            src = self.db.execute("SELECT * FROM persons WHERE id = ?", (source_id,)).fetchone()
            dst = self.db.execute("SELECT * FROM persons WHERE id = ?", (target_id,)).fetchone()
            self.db.execute(
                "UPDATE persons SET embedding_sum = ?, name = ? WHERE id = ?",
                (
                    _blob(_vec(dst["embedding_sum"]) + _vec(src["embedding_sum"])),
                    dst["name"] or src["name"],
                    target_id,
                ),
            )
            self.db.execute("UPDATE faces SET person_id = ? WHERE person_id = ?", (target_id, source_id))
            # "Not the same as X" carries over to the merged person.
            for r in self.db.execute(
                "SELECT a, b FROM not_same WHERE a = ? OR b = ?", (source_id, source_id)
            ).fetchall():
                other = r["b"] if r["a"] == source_id else r["a"]
                if other != target_id:
                    self.db.execute(
                        "INSERT OR IGNORE INTO not_same (a, b) VALUES (?, ?)",
                        (min(other, target_id), max(other, target_id)),
                    )
            self.db.execute("DELETE FROM persons WHERE id = ?", (source_id,))
            self.db.commit()

    def mark_not_same(self, a: int, b: int) -> None:
        with self.lock:
            self.db.execute("INSERT OR IGNORE INTO not_same (a, b) VALUES (?, ?)", (min(a, b), max(a, b)))
            self.db.commit()

    def not_same_pairs(self, event_id: int) -> set[tuple[int, int]]:
        rows = self.db.execute(
            "SELECT n.a, n.b FROM not_same n JOIN persons p ON p.id = n.a WHERE p.event_id = ?", (event_id,)
        ).fetchall()
        return {(r["a"], r["b"]) for r in rows}

    def sample_faces(self, person_id: int, count: int = 4) -> list[sqlite3.Row]:
        """A person's clearest faces (hidden photos too), for telling people apart."""
        return self.db.execute(
            "SELECT f.id, ph.filename FROM faces f JOIN photos ph ON ph.id = f.photo_id"
            " WHERE f.person_id = ? ORDER BY f.score DESC, f.id LIMIT ?",
            (person_id, count),
        ).fetchall()

    def move_face(self, face_id: int, person_id: int | None) -> int:
        """File a face under another person, or a new person when person_id is None.

        Returns the person the face now belongs to.
        """
        with self.lock:
            face = self.db.execute(
                "SELECT f.*, p.event_id FROM faces f JOIN photos p ON p.id = f.photo_id WHERE f.id = ?",
                (face_id,),
            ).fetchone()
            embedding = _vec(face["embedding"])
            self._add_embedding(face["person_id"], embedding, sign=-1)
            if person_id is None:
                person_id = self.create_person(embedding, face["event_id"])
            else:
                self._add_embedding(person_id, embedding)
            self.db.execute("UPDATE faces SET person_id = ? WHERE id = ?", (person_id, face_id))
            self._drop_empty_persons()
            self.db.commit()
            return person_id

    def _drop_empty_persons(self) -> None:
        self.db.execute("DELETE FROM persons WHERE id NOT IN (SELECT DISTINCT person_id FROM faces)")

    # ---- photos --------------------------------------------------------
    def add_photo(
        self,
        filename: str,
        original_name: str | None,
        width: int,
        height: int,
        event_id: int,
        pending: bool = False,
        device_id: int | None = None,
        sha256: str | None = None,
    ) -> int:
        """A pending photo waits, hidden, until an admin approves it."""
        photo_id = self._next_id("photos")
        self.db.execute(
            "INSERT INTO photos (id, event_id, filename, original_name, width, height, created_at, hidden, pending,"
            " device_id, sha256) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                photo_id, event_id, filename, original_name, width, height, _now(), int(pending), int(pending),
                device_id, sha256,
            ),
        )
        return photo_id

    def photo_by_hash(self, event_id: int, sha256: str) -> sqlite3.Row | None:
        """The photo in this event that was uploaded from exactly this file, if any."""
        return self.db.execute(
            "SELECT * FROM photos WHERE event_id = ? AND sha256 = ? ORDER BY id LIMIT 1", (event_id, sha256)
        ).fetchone()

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

    def set_hidden(self, photo_id: int, hidden: bool) -> None:
        """Hiding or showing a photo also settles it, if it was waiting for approval."""
        self.db.execute("UPDATE photos SET hidden = ?, pending = 0 WHERE id = ?", (int(hidden), photo_id))
        self.db.commit()

    def set_starred(self, photo_id: int, starred: bool) -> None:
        self.db.execute("UPDATE photos SET starred = ? WHERE id = ?", (int(starred), photo_id))
        self.db.commit()

    def list_photos(
        self,
        limit: int,
        offset: int,
        person_ids: list[int] | None = None,
        event_id: int | None = None,
        include_hidden: bool = False,
        status: str | None = None,
        photo_ids: list[int] | None = None,
    ) -> list[sqlite3.Row]:
        """Newest first. With person_ids, only photos that include every one of those people.

        status narrows further: "starred", "pending" or "hidden" (hidden by an admin, not pending).
        """
        where, params = self._photo_filter(person_ids, event_id, include_hidden, status, photo_ids)
        return self.db.execute(
            f"SELECT p.* FROM photos p {where} ORDER BY p.id DESC LIMIT ? OFFSET ?", (*params, limit, offset)
        ).fetchall()

    def count_photos(
        self,
        person_ids: list[int] | None = None,
        event_id: int | None = None,
        include_hidden: bool = False,
        status: str | None = None,
        photo_ids: list[int] | None = None,
    ) -> int:
        where, params = self._photo_filter(person_ids, event_id, include_hidden, status, photo_ids)
        return self.db.execute(f"SELECT COUNT(*) FROM photos p {where}", params).fetchone()[0]

    @staticmethod
    def _photo_filter(
        person_ids: list[int] | None,
        event_id: int | None,
        include_hidden: bool,
        status: str | None = None,
        photo_ids: list[int] | None = None,
    ) -> tuple[str, tuple]:
        conds, params = [], []
        if photo_ids is not None:
            # Only these photos (a guest's favourites); an empty list matches nothing.
            wanted = sorted(set(photo_ids))
            conds.append(f"p.id IN ({','.join('?' * len(wanted))})" if wanted else "0")
            params += wanted
        if status == "starred":
            conds.append("p.starred = 1")
        elif status == "pending":
            conds.append("p.pending = 1")
        elif status == "hidden":
            conds.append("p.hidden = 1 AND p.pending = 0")
        if event_id is not None:
            conds.append("p.event_id = ?")
            params.append(event_id)
        if not include_hidden:
            conds.append("p.hidden = 0")
        ids = sorted(set(person_ids or []))
        if ids:
            marks = ",".join("?" * len(ids))
            conds.append(
                f"""(SELECT COUNT(DISTINCT f.person_id) FROM faces f
                     WHERE f.photo_id = p.id AND f.person_id IN ({marks})) = ?"""
            )
            params += [*ids, len(ids)]
        return (f"WHERE {' AND '.join(conds)}" if conds else ""), tuple(params)

    def faces_for_photo(self, photo_id: int) -> list[sqlite3.Row]:
        return self.db.execute(
            "SELECT id, person_id, x1, y1, x2, y2, score FROM faces WHERE photo_id = ? ORDER BY x1", (photo_id,)
        ).fetchall()

    def faces_for_photos(self, photo_ids: list[int]) -> dict[int, list[sqlite3.Row]]:
        """The faces of many photos in one go, for photo lists."""
        faces: dict[int, list[sqlite3.Row]] = {photo_id: [] for photo_id in photo_ids}
        marks = ",".join("?" * len(photo_ids))
        for row in self.db.execute(
            f"SELECT id, photo_id, person_id, x1, y1, x2, y2, score FROM faces"
            f" WHERE photo_id IN ({marks}) ORDER BY x1",
            photo_ids,
        ):
            faces[row["photo_id"]].append(row)
        return faces

    def get_face(self, face_id: int) -> sqlite3.Row | None:
        return self.db.execute(
            "SELECT f.*, p.filename, p.event_id, p.hidden FROM faces f JOIN photos p ON p.id = f.photo_id"
            " WHERE f.id = ?",
            (face_id,),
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
            self._add_embedding(f["person_id"], _vec(f["embedding"]), sign=-1)
            (self.thumb_dir / f"{f['id']}.jpg").unlink(missing_ok=True)
        self.db.execute("DELETE FROM faces WHERE photo_id = ?", (photo_id,))
        self.db.execute("DELETE FROM photos WHERE id = ?", (photo_id,))
        # People left without any face are removed.
        self._drop_empty_persons()
        self.db.commit()
        return photo["filename"]
