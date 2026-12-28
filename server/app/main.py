"""facegallery API: upload photos, find faces, group photos by person.

Run from the server/ folder:
    uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000
"""
import hashlib
import hmac
import io
import json
import secrets
import logging
import os
import random
import re
import tempfile
import threading
import time
import uuid
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from html import escape
from typing import Literal
from collections import defaultdict
from urllib.parse import parse_qs, quote, urlencode

import numpy as np
import segno
from fastapi import BackgroundTasks, Body, FastAPI, File, HTTPException, Query, Request, Response, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from PIL import Image, ImageOps, UnidentifiedImageError

try:  # iPhone photos (HEIC), for uploads from the admin page
    from pillow_heif import register_heif_opener

    register_heif_opener()
except ImportError:  # optional: without it, HEIC files are refused as "not an image"
    pass
from pydantic import BaseModel, Field, TypeAdapter
from starlette.background import BackgroundTask

from .auth import HEADER, PinGuard
from .config import Settings
from .faces import FaceEngine, InsightFaceEngine
from .grouping import match_faces, normalise
from .store import Store

logger = logging.getLogger(__name__)

THUMB_SIZE = 256
PREVIEW_SIZE = 720
SCREEN_SIZE = 1920  # the live screen's copy: sharp on a TV, a fraction of the full file
VIEW_SIZE = 1280  # the gallery's photo viewer on a phone: about a third of the full file
# Copies of a photo: name prefix on disk and longest side.
PREVIEW_SIDES = {"grid": ("photo", PREVIEW_SIZE), "view": ("view", VIEW_SIZE), "screen": ("screen", SCREEN_SIZE)}
FAVOURITES_LIMIT = 200
COUNTDOWN_MAX = 10
ZIP_LIMIT = 1000
STATIC_DIR = Path(__file__).parent / "static"
BULK_LIMIT = 500
# Cookies the web pages get after a PIN is typed in. Their value is signed with
# the server's secret and the PIN, so changing a PIN signs everyone out.
GALLERY_COOKIE = "fg_gallery"
LIVE_COOKIE = "fg_live"
ADMIN_COOKIE = "fg_admin"
# Team phones (the app): each sends its own secret key once the admin approved it.
DEVICE_HEADER = "X-Device-Token"
MAX_WAITING_REQUESTS = 30  # access requests waiting for the admin, all phones together
REQUESTS_PER_ADDRESS = 5  # access requests one network address may send ...
REQUEST_WINDOW = 3600  # ... per this many seconds

# ---- caching -----------------------------------------------------------------
# Image and script addresses carry a ?v= tag that changes whenever the file behind them
# changes, so browsers (and, for scripts and styles, Cloudflare) can keep them for a long
# time. An address without the right tag is checked with the server every time.
YEAR = 365 * 24 * 3600
# Photos stay "private" when the gallery has a PIN, an end date or is closed, and when a
# photo is hidden: only the guest's own browser keeps them, never Cloudflare.
IMAGE_KEEP = f"private, max-age={YEAR}, immutable"
# A gallery open to everyone: Cloudflare may keep a photo for a day and hand it to the next
# guest itself (it needs a cache rule for that, see the README), so hundreds of phones
# don't all fetch it from this server.
IMAGE_SHARE = f"public, max-age={YEAR}, s-maxage=86400, immutable"
IMAGE_CHECK = "private, no-cache"
STATIC_KEEP = f"public, max-age={YEAR}, immutable"
# Fonts are linked from the CSS without a tag. They never change (a new font gets a new name).
FONT_KEEP = "public, max-age=2592000"
# "private" everywhere else: a Cloudflare cache rule that is set too wide must never keep a
# page, a list or a setting and hand it to someone else.
CHECK = "private, no-cache"


class NeverShared:
    """Answers that say nothing about caching (most of the API) are marked private, so no
    cache between the server and the guest keeps them."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)

        async def marked(message):
            if message["type"] == "http.response.start":
                headers = message.setdefault("headers", [])
                if not any(name.lower() == b"cache-control" for name, _ in headers):
                    headers.append((b"cache-control", CHECK.encode()))
            await send(message)

        await self.app(scope, receive, marked)


class Answers:
    """Lists that many guests ask for every few seconds (photos, people), worked out once and
    reused until something in the database changes."""

    def __init__(self, store: Store):
        self.store = store
        self.items: dict = {}
        self.lock = threading.Lock()

    def get(self, key, make):
        """make() -> (bytes, headers). Returns (etag, bytes, headers)."""
        version = self.store.version
        hit = self.items.get(key)
        if hit and hit[0] == version:
            return hit[1]
        with self.lock:  # one guest works it out, the others wait for that answer
            version = self.store.version
            hit = self.items.get(key)
            if hit and hit[0] == version:
                return hit[1]
            body, headers = make()
            answer = (f'"{hashlib.sha1(body).hexdigest()[:20]}"', body, headers)
            if len(self.items) > 300:
                self.items.clear()
            self.items[key] = (version, answer)
            return answer

    def reply(self, request: Request, key, make) -> Response:
        etag, body, headers = self.get(key, make)
        # Browsers keep the answer and ask "still the same?": then nothing is sent again.
        headers = {**headers, "ETag": etag, "Cache-Control": "private, no-cache"}
        if etag in request.headers.get("if-none-match", ""):
            return Response(status_code=304, headers=headers)
        return Response(body, media_type="application/json", headers=headers)


def file_version(filename: str) -> str:
    """The ?v= tag for a photo and its faces. Photo files get a fresh random name on upload,
    so this changes when an id is reused after a delete."""
    return Path(filename).stem[:12]


_static_versions: dict[str, tuple[tuple[int, int], str]] = {}


def static_version(rel: str) -> str | None:
    """The ?v= tag for a file in static/: a hash of its contents (recomputed when it changes)."""
    path = STATIC_DIR / rel
    try:
        st = path.stat()
    except OSError:
        return None
    key = (st.st_mtime_ns, st.st_size)
    hit = _static_versions.get(rel)
    if hit and hit[0] == key:
        return hit[1]
    version = hashlib.sha256(path.read_bytes()).hexdigest()[:10]
    _static_versions[rel] = (key, version)
    return version


def page_html(name: str) -> str:
    """A page from static/ with ?v= tags on its scripts and styles, so a server update reaches
    every phone straight away while unchanged files stay cached."""

    def tag(match: re.Match) -> str:
        rel = match.group(1)
        version = None if rel.startswith("fonts/") else static_version(rel)
        return f'"/static/{rel}?v={version}"' if version else match.group(0)

    return re.sub(r'"/static/([^"?]+)"', tag, (STATIC_DIR / name).read_text(encoding="utf-8"))


def page_response(html: str) -> Response:
    return Response(html, media_type="text/html", headers={"Cache-Control": CHECK})


class VersionedStatic(StaticFiles):
    """static/ files: kept for a year when asked for with their current ?v= tag."""

    async def get_response(self, path: str, scope) -> Response:
        response = await super().get_response(path, scope)
        if response.status_code in (200, 304):
            rel = path.replace(os.sep, "/")
            asked = parse_qs(scope.get("query_string", b"").decode()).get("v", [None])[0]
            if rel.startswith("fonts/"):
                response.headers["Cache-Control"] = FONT_KEEP
            elif asked and asked == static_version(rel):
                response.headers["Cache-Control"] = STATIC_KEEP
            else:
                response.headers["Cache-Control"] = CHECK
        return response


class FaceOut(BaseModel):
    id: int
    person_id: int
    bbox: list[float]
    score: float
    thumb_url: str


class PhotoOut(BaseModel):
    id: int
    event_id: int
    url: str
    preview_url: str
    view_url: str
    width: int
    height: int
    created_at: str
    hidden: bool
    pending: bool = False
    starred: bool = False
    device_id: int | None = Field(None, description="The team phone that uploaded it (see /admin/team)")
    faces: list[FaceOut]


class PersonOut(BaseModel):
    id: int
    name: str | None
    face_count: int
    photo_count: int
    latest_photo_id: int  # photo ids grow with each upload, so this sorts people by when they were last seen
    cover_url: str


class PersonDetail(PersonOut):
    photos: list[PhotoOut]


class PersonUpdate(BaseModel):
    name: str | None


class MergeIn(BaseModel):
    into: int = Field(description="The person who keeps all the faces")


class LookAlike(PersonOut):
    faces: list[str] = Field(description="Up to 4 face thumbnails, clearest first")


class LookAlikePair(BaseModel):
    a: int
    b: int
    score: float = Field(description="How alike the two look, 0 to 1")


class LookAlikesOut(BaseModel):
    people: dict[int, LookAlike]
    pairs: list[LookAlikePair]


class NotSameIn(BaseModel):
    a: int
    b: int


class FaceMove(BaseModel):
    person_id: int | None = Field(description="Who the face is; null for someone new")


class PhotoUpdate(BaseModel):
    hidden: bool | None = Field(default=None, description="false also approves a pending photo")
    starred: bool | None = None


class BulkIn(BaseModel):
    ids: list[int] = Field(min_length=1, max_length=BULK_LIMIT)
    action: Literal["hide", "show", "approve", "star", "unstar", "delete"]


class AdminPinIn(BaseModel):
    current: str = Field("", max_length=64)
    new: str = Field(min_length=4, max_length=32)


class LiveShowIn(BaseModel):
    ids: list[int] = Field(default=[], max_length=100)
    only: bool = Field(False, description="Keep showing just these photos until this is called again")


# Every look the live screen has (static/live.js THEMES and the admin page's list must match).
LiveTheme = Literal[
        "christmas", "frost", "starlight", "candycane", "fireside", "plain", "gold", "party", "bright", "elmeasure",
        "elx-snow", "elx-lights", "elx-star", "elx-pine", "elx-baubles", "elx-gift", "elx-skyline", "elx-circuit", "elx-white", "elx-wreath", "elx-candy", "elx-aurora",
]


def theme_now(cfg: "AdminConfig", now: float | None = None) -> tuple[str, int | None]:
    """The look the live screen shows at this moment, and the seconds until it changes (None: it stays).

    It depends only on the clock, so every screen changes at the same time and a restart keeps the place."""
    themes = list(dict.fromkeys(cfg.live_theme_set))
    if cfg.live_theme_mode != "rotate" or not themes:
        return cfg.live_theme, None
    if len(themes) == 1:
        return themes[0], None
    span = cfg.live_theme_minutes * 60
    now = time.time() if now is None else now
    slot = int(now // span)
    left = max(1, int(span - now % span))
    count = len(themes)
    if cfg.live_theme_order == "order" or count == 2:
        return themes[slot % count], left

    def shuffled(cycle: int) -> list[str]:
        order = themes[:]
        random.Random(cycle * 7919 + count).shuffle(order)
        return order

    cycle, place = divmod(slot, count)
    order = shuffled(cycle)
    if order[0] == shuffled(cycle - 1)[-1]:  # never the same look twice in a row
        order[0], order[1] = order[1], order[0]
    return order[place], left


class AdminConfig(BaseModel):
    """Settings changed from the web admin page, kept in the database."""

    # New photos wait, hidden, until an admin approves them.
    approval_required: bool = False
    # Guest gallery
    gallery_open: bool = True
    closed_message: str = Field("The gallery is closed for now. Check back soon.", max_length=300)
    gallery_pin: str = Field("", max_length=32)
    gallery_expires_at: datetime | None = None
    downloads_enabled: bool = True
    # Live screen
    live_enabled: bool = True
    live_pin: str = Field("", max_length=32)
    live_interval: int = Field(7, ge=3, le=120)
    live_starred_only: bool = False
    live_theme: LiveTheme = "christmas"
    # one: always live_theme. rotate: the screen changes between the looks in live_theme_set,
    # each staying for live_theme_minutes, in the order given or shuffled.
    live_theme_mode: Literal["one", "rotate"] = "one"
    live_theme_set: list[LiveTheme] = Field(default_factory=list, max_length=60)
    live_theme_minutes: int = Field(5, ge=1, le=240)
    live_theme_order: Literal["order", "random"] = "order"
    live_title: str = Field("", max_length=120)
    live_message: str = Field("", max_length=200)
    # single: one photo at a time; mosaic: a wall of photos; mixed: mostly single, a wall now and then;
    # polaroid: prints dropping onto a pile; pair: two photos side by side; filmstrip: one photo with
    # a strip of the latest below; spotlight: single photos, and now and then one person with theirs
    live_layout: Literal["single", "mosaic", "mixed", "polaroid", "pair", "filmstrip", "spotlight"] = "mixed"
    # normal: title above and footer below; large: smaller title and footer; full: no title, the
    # photo fills the screen and the footer sits on top of it
    live_size: Literal["normal", "large", "full"] = "normal"
    live_names: bool = True
    live_motion: bool = True
    live_counter: bool = True
    live_countdown: bool = True
    # Background music on the live screen: off, the built-in carols, or the host's own files.
    live_music: Literal["off", "carols", "mine"] = "off"
    live_music_volume: int = Field(60, ge=0, le=100)
    # Which built-in carols play; empty plays them all.
    live_music_songs: list[Literal["jingle", "deck", "wish", "silent"]] = Field(default_factory=list)
    # Guest gallery look and extras
    gallery_theme: Literal["classic", "midnight", "festive", "blush"] = "classic"
    gallery_layout: Literal["grid", "masonry", "feed"] = "grid"
    guest_naming: bool = True
    favourites_enabled: bool = True
    # The gallery's address from outside the party Wi-Fi (a tunnel such as Cloudflare's),
    # used in shared links and QR codes. Empty: links use the address the guest opened.
    public_url: str = Field("", max_length=200, pattern=r"^(https?://[^\s/?#]+[^\s?#]*)?$")
    # Team members send their access request here on WhatsApp: country code and number.
    whatsapp_number: str = Field("", max_length=16, pattern=r"^(\+?[0-9]{7,15})?$")


class AdminConfigUpdate(BaseModel):
    approval_required: bool | None = None
    gallery_open: bool | None = None
    closed_message: str | None = None
    gallery_pin: str | None = None
    gallery_expires_at: datetime | None = None
    clear_expiry: bool = False
    downloads_enabled: bool | None = None
    live_enabled: bool | None = None
    live_pin: str | None = None
    live_interval: int | None = None
    live_starred_only: bool | None = None
    live_theme: str | None = None
    live_theme_mode: str | None = None
    live_theme_set: list[str] | None = None
    live_theme_minutes: int | None = None
    live_theme_order: str | None = None
    live_title: str | None = None
    live_message: str | None = None
    live_layout: str | None = None
    live_size: str | None = None
    live_names: bool | None = None
    live_motion: bool | None = None
    live_counter: bool | None = None
    live_countdown: bool | None = None
    live_music: str | None = None
    live_music_volume: int | None = None
    live_music_songs: list[str] | None = None
    gallery_theme: str | None = None
    gallery_layout: str | None = None
    guest_naming: bool | None = None
    favourites_enabled: bool | None = None
    public_url: str | None = None
    whatsapp_number: str | None = None


class NameIn(BaseModel):
    name: str = Field(min_length=1, max_length=60)


class AccessRequestIn(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    phone: str = Field(min_length=7, max_length=24)


class TeamAccessOut(BaseModel):
    id: int
    name: str
    status: Literal["waiting", "approved"]
    code: str = Field(description="Short code the team member sends the admin, to match the request")
    whatsapp_url: str | None = Field(None, description="Opens WhatsApp with the request written out")
    token: str | None = Field(None, description="The phone's secret key: only in the reply to the request")
    gallery_url: str = Field(description="The gallery's address for guests (the public one when set), for the booth's QR code")


class TeamDeviceOut(BaseModel):
    id: int
    name: str
    phone: str
    code: str
    status: Literal["waiting", "approved"]
    created_at: str
    approved_at: str | None
    last_seen: str | None
    photo_count: int


class CountdownIn(BaseModel):
    seconds: int = Field(0, ge=0, le=COUNTDOWN_MAX)


class UnlockIn(BaseModel):
    pin: str = Field(max_length=64)
    scope: Literal["gallery", "live"] = "gallery"


class EventOut(BaseModel):
    id: int
    name: str
    created_at: str
    active: bool
    photo_count: int
    person_count: int


class EventIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)


class EventUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    active: bool | None = None


class SearchOut(BaseModel):
    person_id: int | None
    faces_found: int


def create_app(settings: Settings | None = None, engine: FaceEngine | None = None) -> FastAPI:
    settings = settings or Settings()
    engine = engine or InsightFaceEngine(settings.face_model)
    store = Store(settings.data_dir)
    guard = PinGuard(store.admin_pin(settings.admin_pin))
    # Each web PIN gets its own lockout, so guessing one doesn't lock the booth out.
    gallery_guard = PinGuard("")
    live_guard = PinGuard("")

    app = FastAPI(title="facegallery", version="0.2.0")
    app.add_middleware(NeverShared)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_methods=["*"],
        allow_headers=["*"],
        expose_headers=["X-Total-Count", "Content-Disposition"],
    )
    app.state.store = store
    answers = Answers(store)
    photo_list = TypeAdapter(list[PhotoOut])
    person_list = TypeAdapter(list[PersonOut])
    # The booth's latest countdown, for the live screen: kept in memory, it only matters for seconds.
    countdown = {"id": 0, "ends": 0.0}
    # Photos the host picked for the live screen: shown next, or the only ones shown. In memory
    # too: after a restart the live screen goes back to all photos.
    picked = {"id": 0, "ids": [], "only": False}
    app.mount("/static", VersionedStatic(directory=STATIC_DIR), name="static")

    # ---- helpers ----------------------------------------------------------
    def photo_out(row, faces=None) -> PhotoOut:
        v = file_version(row["filename"])
        return PhotoOut(
            id=row["id"],
            event_id=row["event_id"],
            url=f"/photos/{row['id']}/image?v={v}",
            preview_url=f"/photos/{row['id']}/preview?v={v}",
            view_url=f"/photos/{row['id']}/preview?size=view&v={v}",
            width=row["width"],
            height=row["height"],
            created_at=row["created_at"],
            hidden=bool(row["hidden"]),
            pending=bool(row["pending"]),
            starred=bool(row["starred"]),
            device_id=row["device_id"],
            faces=[
                FaceOut(
                    id=f["id"],
                    person_id=f["person_id"],
                    bbox=[f["x1"], f["y1"], f["x2"], f["y2"]],
                    score=f["score"],
                    thumb_url=f"/faces/{f['id']}/thumb?v={v}",
                )
                for f in (store.faces_for_photo(row["id"]) if faces is None else faces)
            ],
        )

    def cover_url(row) -> str:
        v = file_version(row["cover_filename"] or "")
        return f"/faces/{row['cover_face_id']}/thumb?v={v}"

    def person_out(row) -> PersonOut:
        return PersonOut(
            id=row["id"],
            name=row["name"],
            face_count=row["face_count"],
            photo_count=row["photo_count"],
            latest_photo_id=row["latest_photo_id"],
            cover_url=cover_url(row),
        )

    def event_out(row) -> EventOut:
        return EventOut(
            id=row["id"],
            name=row["name"],
            created_at=row["created_at"],
            active=row["id"] == store.active_event_id(),
            photo_count=row["photo_count"],
            person_count=row["person_count"],
        )

    # ---- access ----------------------------------------------------------------
    parsed: dict = {"raw": None, "config": None}

    def config() -> AdminConfig:
        raw = store.get_config()  # the same dict until the settings are saved again
        if raw is not parsed["raw"]:
            parsed["config"], parsed["raw"] = AdminConfig.model_validate(raw), raw
        return parsed["config"]

    def token(kind: str, pin: str) -> str:
        return hmac.new(store.secret(), f"{kind}:{pin}".encode(), hashlib.sha256).hexdigest()

    def has_cookie(request: Request, name: str, kind: str, pin: str) -> bool:
        value = request.cookies.get(name)
        return bool(value) and hmac.compare_digest(value, token(kind, pin))

    def admin_viewer(request: Request) -> bool:
        """An admin looking: the app with its PIN header, or the web admin page's cookie."""
        if has_cookie(request, ADMIN_COOKIE, "admin", guard.pin):
            return True
        return guard.required and guard.is_admin(request)

    # ---- team phones -----------------------------------------------------------
    def clean_phone(value: str) -> str:
        """+ and digits only: "+91 98450-12345" -> "+919845012345"."""
        value = value.strip()
        digits = "".join(c for c in value if c.isdigit())
        return ("+" if value.startswith("+") else "") + digits

    def team_device(request: Request, approved: bool = False):
        """The team phone sending this request (by its secret key), if any."""
        key = request.headers.get(DEVICE_HEADER)
        if not key:
            return None
        device = store.device_by_token(hashlib.sha256(key.encode()).hexdigest())
        if device is None or (approved and not device["approved_at"]):
            return None
        return device

    def require_uploader(request: Request) -> int | None:
        """Uploads need the admin PIN or an approved team phone. Returns the phone's id."""
        if DEVICE_HEADER in request.headers:
            device = team_device(request)
            if device is None:
                raise HTTPException(401, "This phone isn't on the team any more. Ask for access again.")
            if not device["approved_at"]:
                raise HTTPException(403, "Waiting for the host to approve this phone")
            store.touch_device(device["id"])
            return device["id"]
        guard.require(request)
        return None

    def whatsapp_link(request: Request, device) -> str | None:
        cfg = config()
        number = cfg.whatsapp_number.lstrip("+")
        if not number:
            return None
        base = (cfg.public_url or str(request.base_url)).rstrip("/")
        text = (
            "Hi! Please let me upload photos to Face Gallery.\n"
            f"Name: {device['name']}\n"
            f"Code: {device['code']}\n"
            f"Approve here: {base}/admin#team-{device['id']}"
        )
        return f"https://wa.me/{number}?text={quote(text)}"

    def team_access_out(request: Request, device, token: str | None = None) -> TeamAccessOut:
        return TeamAccessOut(
            id=device["id"],
            name=device["name"],
            status="approved" if device["approved_at"] else "waiting",
            code=device["code"],
            whatsapp_url=whatsapp_link(request, device),
            token=token,
            gallery_url=(config().public_url or str(request.base_url)).rstrip("/") + "/",
        )

    recent_requests: dict[str, list[float]] = defaultdict(list)

    def expired(cfg: AdminConfig) -> bool:
        when = cfg.gallery_expires_at
        if when is None:
            return False
        if when.tzinfo is None:
            when = when.replace(tzinfo=timezone.utc)
        return datetime.now(timezone.utc) >= when

    def gallery_status(request: Request, cfg: AdminConfig) -> str:
        """open, pin (needs the gallery PIN), closed or expired, for a guest."""
        if not cfg.gallery_open:
            return "closed"
        if expired(cfg):
            return "expired"
        if cfg.gallery_pin and not has_cookie(request, GALLERY_COOKIE, "gallery", cfg.gallery_pin):
            return "pin"
        return "open"

    def live_status(request: Request, cfg: AdminConfig) -> tuple[str, str | None]:
        """(open | pin | closed | off, which PIN to ask for) for the live screen."""
        if not cfg.live_enabled:
            return "off", None
        if cfg.live_pin:
            return ("open", None) if has_cookie(request, LIVE_COOKIE, "live", cfg.live_pin) else ("pin", "live")
        status = gallery_status(request, cfg)
        if status == "pin":
            return "pin", "gallery"
        return ("open" if status == "open" else "closed"), None

    def require_view(request: Request) -> AdminConfig:
        """Guests may look at photos while the gallery is open to them, or through an unlocked live screen."""
        cfg = config()
        if admin_viewer(request) or team_device(request, approved=True):
            return cfg
        status = gallery_status(request, cfg)
        if status == "open":
            return cfg
        if cfg.live_enabled and cfg.live_pin and has_cookie(request, LIVE_COOKIE, "live", cfg.live_pin):
            return cfg
        if status == "pin":
            raise HTTPException(401, "This gallery needs its PIN")
        if status == "expired":
            raise HTTPException(403, "This gallery link has expired")
        raise HTTPException(403, cfg.closed_message or "The gallery is closed")

    def require_downloads(request: Request, cfg: AdminConfig) -> None:
        if not cfg.downloads_enabled and not admin_viewer(request):
            raise HTTPException(403, "Downloads are turned off for this gallery")

    def show_hidden(request: Request, asked: bool) -> bool:
        """Hidden photos are only listed for admins who ask for them."""
        if asked:
            guard.require(request)
        return asked

    def event_or_active(event: int | None) -> int:
        if event is None:
            return store.active_event_id()
        if store.get_event(event) is None:
            raise HTTPException(404, "Event not found")
        return event

    def visible_photo(request: Request, photo_id: int):
        """The photo, or 404 when it doesn't exist or is hidden from this visitor."""
        require_view(request)
        row = store.get_photo(photo_id)
        if row is None or (row["hidden"] and not admin_viewer(request)):
            raise HTTPException(404, "Photo not found")
        return row

    def read_upload(file: UploadFile) -> bytes:
        data = file.file.read(settings.max_upload_bytes + 1)
        if len(data) > settings.max_upload_bytes:
            raise HTTPException(413, f"Photo is larger than {settings.max_upload_bytes // (1024 * 1024)} MB")
        return data

    def read_image(file: UploadFile | bytes) -> Image.Image:
        data = file if isinstance(file, bytes) else read_upload(file)
        try:
            img = Image.open(io.BytesIO(data))
            img = ImageOps.exif_transpose(img).convert("RGB")  # phone photos carry their rotation in EXIF
        except (UnidentifiedImageError, OSError):
            raise HTTPException(400, "The file is not an image")
        img.thumbnail((settings.max_image_side, settings.max_image_side))
        return img

    def detect(img: Image.Image):
        return [
            d for d in engine.detect(np.asarray(img)[:, :, ::-1].copy())  # RGB -> BGR
            if d.score >= settings.min_face_score
        ]

    def image_cache(asked: str | None, filename: str, hidden: bool = True) -> str:
        """Keep an image for good when it was asked for with its current tag; a hidden or
        deleted photo then drops out of the photo lists, so pages stop showing it."""
        if not asked or asked != file_version(filename):
            return IMAGE_CHECK
        cfg = config()
        open_to_all = cfg.gallery_open and not cfg.gallery_pin and cfg.gallery_expires_at is None
        return IMAGE_SHARE if open_to_all and not hidden else IMAGE_KEEP

    def remove_photo_files(photo_id: int, filename: str) -> None:
        (store.photo_dir / filename).unlink(missing_ok=True)
        for prefix, _ in PREVIEW_SIDES.values():
            for ext in ("jpg", "webp"):
                (store.thumb_dir / f"{prefix}-{photo_id}.{ext}").unlink(missing_ok=True)
        for face_thumb in store.thumb_dir.glob(f"face-*-{file_version(filename)}.jpg"):
            face_thumb.unlink(missing_ok=True)

    def delete_photo_and_files(photo_id: int) -> bool:
        with store.lock:
            filename = store.delete_photo(photo_id)
        if filename is None:
            return False
        remove_photo_files(photo_id, filename)
        return True

    # ---- pages --------------------------------------------------------------
    @app.get("/", include_in_schema=False)
    def gallery(request: Request, photo: int | None = None):
        # The guest gallery: faces as filters, new photos appear on their own.
        html = page_html("gallery.html")
        if photo is None:
            return page_response(html)
        # A shared photo link: give chat apps a preview, but only of an open gallery's visible photo.
        row = store.get_photo(photo)
        cfg = config()
        if row is not None and not row["hidden"] and not row["pending"] and gallery_status(request, cfg) == "open":
            base = (cfg.public_url or str(request.base_url)).rstrip("/")
            event = store.get_event(row["event_id"])
            title = escape(event["name"] if event and event["name"] != "My event" else "Face Gallery")
            meta = (
                f'<meta property="og:title" content="A photo from {title}">\n'
                f'  <meta property="og:image" content="{escape(base)}/photos/{row["id"]}/preview?v={file_version(row["filename"])}">\n'
                f'  <meta property="og:type" content="website">\n'
            )
            html = html.replace("<title>", meta + "  <title>", 1)
        return page_response(html)

    @app.get("/live", include_in_schema=False)
    def live():
        # A slideshow of the newest photos, for a screen next to the booth.
        return page_response(page_html("live.html"))

    @app.get("/gallery-qr.svg", include_in_schema=False)
    def gallery_qr(
        request: Request,
        dark: str = "26332E",
        light: str = "F8FAF9",
        event: int | None = None,
        person: list[int] = Query(default=[], max_length=20),
    ):
        """QR code for the gallery (one event's, with event; some people's photos, with person),
        at the public address when one is set, else the address this request came to."""
        colour = lambda v: f"#{v}" if len(v) in (3, 6) and all(c in "0123456789abcdefABCDEF" for c in v) else None
        public = config().public_url
        params = [("event", event)] if event else []
        params += [("person", p) for p in person]
        url = (f"{public}/" if public else str(request.base_url)) + (f"?{urlencode(params)}" if params else "")
        buf = io.BytesIO()
        segno.make(url, error="m").save(
            buf, kind="svg", scale=10, border=0, dark=colour(dark) or "#26332E", light=colour(light)
        )
        return Response(buf.getvalue(), media_type="image/svg+xml")

    # ---- status ------------------------------------------------------------
    @app.get("/health")
    def health():
        return {"status": "ok", "pin_required": guard.required}

    @app.get("/admin", status_code=204)
    def check_pin(request: Request):
        """204 when the request's PIN is right (or no PIN is set), else 401.

        A browser opening /admin (asking for HTML, without the PIN header) gets the web admin page.
        """
        if HEADER not in request.headers and "text/html" in request.headers.get("accept", ""):
            return page_response(page_html("admin.html"))
        guard.require(request)
        return Response(status_code=204)

    @app.post("/admin/session", status_code=204)
    def admin_sign_in(request: Request, response: Response):
        """Signs the web admin page in, so its images load without the PIN header.

        Changes still need the X-Admin-Pin header, so other sites can't make them through the cookie.
        """
        guard.require(request)
        response.set_cookie(
            ADMIN_COOKIE, token("admin", guard.pin), max_age=12 * 3600, httponly=True, samesite="strict"
        )
        response.status_code = 204
        return response

    @app.post("/admin/pin", status_code=204)
    def change_admin_pin(request: Request, response: Response, body: AdminPinIn):
        """Change the admin PIN. Team phones keep working (they use their own keys); other
        signed-in admin pages have to sign in again."""
        guard.require(request)
        if guard.required and not guard.check(request, body.current):
            raise HTTPException(403, "The current PIN isn't right")
        new = body.new.strip()
        if len(new) < 4:
            raise HTTPException(422, "The new PIN needs at least 4 characters")
        store.set_admin_pin(new, settings.admin_pin)
        guard.pin = new
        response.set_cookie(
            ADMIN_COOKIE, token("admin", guard.pin), max_age=12 * 3600, httponly=True, samesite="strict"
        )
        response.status_code = 204
        return response

    @app.delete("/admin/session", status_code=204)
    def admin_sign_out(response: Response):
        response.delete_cookie(ADMIN_COOKIE)
        response.status_code = 204
        return response

    @app.get("/admin/settings")
    def get_admin_settings(request: Request):
        guard.require(request)
        return {**config().model_dump(mode="json"), "admin_pin_set": guard.required}

    @app.put("/admin/settings")
    def update_admin_settings(request: Request, body: AdminConfigUpdate):
        guard.require(request)
        changes = body.model_dump(exclude_unset=True, exclude={"clear_expiry"})
        for key in ("gallery_pin", "live_pin", "closed_message", "live_title", "live_message", "public_url"):
            if isinstance(changes.get(key), str):
                changes[key] = changes[key].strip()
        if isinstance(changes.get("public_url"), str):
            changes["public_url"] = changes["public_url"].rstrip("/")
        if isinstance(changes.get("whatsapp_number"), str):
            changes["whatsapp_number"] = clean_phone(changes["whatsapp_number"])
        merged = {**config().model_dump(), **{k: v for k, v in changes.items() if v is not None}}
        if body.clear_expiry:
            merged["gallery_expires_at"] = None
        try:
            cfg = AdminConfig.model_validate(merged)
        except ValueError as err:
            raise HTTPException(422, str(err))
        store.set_config(cfg.model_dump(mode="json"))
        return {**cfg.model_dump(mode="json"), "admin_pin_set": guard.required}

    @app.get("/admin/stats")
    def admin_stats(request: Request):
        guard.require(request)
        return {**store.stats(), "pin_required": guard.required, "active_event": store.active_event_id()}

    # ---- team phones -----------------------------------------------------------
    @app.post("/team/requests", response_model=TeamAccessOut, status_code=201)
    def ask_for_access(request: Request, body: AccessRequestIn):
        """A team member's phone asks to upload photos. Keep the token: it is shown only once."""
        name = " ".join(body.name.split())
        phone = clean_phone(body.phone)
        if not name:
            raise HTTPException(422, "Type your name")
        if not 7 <= len(phone.lstrip("+")) <= 15:
            raise HTTPException(422, "Type your phone number with its country code, like +91 98450 12345")
        client = request.client.host if request.client else "?"
        now = time.monotonic()
        times = [t for t in recent_requests[client] if now - t < REQUEST_WINDOW]
        if len(times) >= REQUESTS_PER_ADDRESS:
            raise HTTPException(429, "Too many requests from this network. Try again later.")
        if store.count_waiting_devices() >= MAX_WAITING_REQUESTS:
            raise HTTPException(429, "Too many requests are waiting. Ask the host to look at them first.")
        recent_requests[client] = [*times, now]
        token = secrets.token_urlsafe(32)
        code = f"{secrets.randbelow(9000) + 1000}"
        token_hash = hashlib.sha256(token.encode()).hexdigest()
        store.add_device(name, phone, code, token_hash)
        return team_access_out(request, store.device_by_token(token_hash), token)

    @app.get("/team/me", response_model=TeamAccessOut)
    def my_access(request: Request):
        """This phone's request: waiting or approved. 401 when it was declined or removed."""
        device = team_device(request)
        if device is None:
            raise HTTPException(401, "This phone isn't on the team. Ask for access again.")
        return team_access_out(request, device)

    @app.get("/admin/team", response_model=list[TeamDeviceOut])
    def list_team(request: Request):
        guard.require(request)
        return [
            TeamDeviceOut(
                id=d["id"],
                name=d["name"],
                phone=d["phone"],
                code=d["code"],
                status="approved" if d["approved_at"] else "waiting",
                created_at=d["created_at"],
                approved_at=d["approved_at"],
                last_seen=d["last_seen"],
                photo_count=d["photo_count"],
            )
            for d in store.list_devices()
        ]

    @app.post("/admin/team/{device_id}/approve", status_code=204)
    def approve_team_phone(request: Request, device_id: int):
        guard.require(request)
        if not store.approve_device(device_id):
            raise HTTPException(404, "Request not found")
        return Response(status_code=204)

    @app.delete("/admin/team/{device_id}", status_code=204)
    def remove_team_phone(request: Request, device_id: int):
        """Decline a request or remove a phone: it stops working and its owner's details are deleted."""
        guard.require(request)
        if not store.delete_device(device_id):
            raise HTTPException(404, "Request not found")
        return Response(status_code=204)

    # ---- guest access --------------------------------------------------------
    @app.get("/access")
    def access(request: Request):
        """What the gallery and live pages may show this visitor."""
        cfg = config()
        status = "open" if admin_viewer(request) else gallery_status(request, cfg)
        live, scope = live_status(request, cfg)
        if admin_viewer(request) and live != "off":
            live, scope = "open", None
        message = {
            "closed": cfg.closed_message,
            "expired": "This gallery link has expired. Thanks for coming!",
        }.get(status, "")
        return {
            "gallery": status,
            "message": message,
            "downloads": cfg.downloads_enabled or admin_viewer(request),
            "live": live,
            "live_pin_scope": scope,
            "theme": cfg.gallery_theme,
            "layout": cfg.gallery_layout,
            "guest_naming": cfg.guest_naming,
            "favourites": cfg.favourites_enabled,
            "public_url": cfg.public_url,
        }

    @app.post("/access", status_code=204)
    def unlock(request: Request, response: Response, body: UnlockIn):
        """Type the gallery or live screen PIN once; the browser keeps a cookie for 30 days."""
        cfg = config()
        pin = cfg.gallery_pin if body.scope == "gallery" else cfg.live_pin
        checker = gallery_guard if body.scope == "gallery" else live_guard
        checker.pin = pin
        if not pin:
            raise HTTPException(400, "There is no PIN to enter")
        if not checker.check(request, body.pin.strip()):
            raise HTTPException(401, "That PIN isn't right")
        name = GALLERY_COOKIE if body.scope == "gallery" else LIVE_COOKIE
        response.set_cookie(name, token(body.scope, pin), max_age=30 * 24 * 3600, httponly=True, samesite="lax")
        response.status_code = 204
        return response

    @app.get("/live/config")
    def live_config(request: Request):
        cfg = config()
        status, scope = live_status(request, cfg)
        if admin_viewer(request) and status != "off":
            status, scope = "open", None
        theme, theme_left = theme_now(cfg)
        return {
            "status": status,
            "pin_scope": scope,
            "interval": cfg.live_interval,
            "starred_only": cfg.live_starred_only,
            "theme": theme,
            "theme_next_in": theme_left,
            "title": cfg.live_title,
            "message": cfg.live_message,
            "layout": cfg.live_layout,
            "size": cfg.live_size,
            "names": cfg.live_names,
            "motion": cfg.live_motion,
            "counter": cfg.live_counter,
            "countdown": cfg.live_countdown,
            "music": cfg.live_music if status == "open" else "off",
            "music_volume": cfg.live_music_volume,
            "music_songs": cfg.live_music_songs,
            "music_tracks": music_tracks() if status == "open" and cfg.live_music == "mine" else [],
        }

    # ---- background music for the live screen ---------------------------------------------
    music_dir = settings.data_dir / "music"
    MUSIC_TYPES = {
        ".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".aac": "audio/aac", ".ogg": "audio/ogg",
        ".oga": "audio/ogg", ".opus": "audio/ogg", ".wav": "audio/wav", ".flac": "audio/flac", ".webm": "audio/webm",
    }
    MUSIC_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ._()-]{0,99}$")
    MAX_TRACKS = 200

    def music_file(name: str) -> Path:
        path = music_dir / name
        if (
            not MUSIC_NAME.match(name)
            or Path(name).suffix.lower() not in MUSIC_TYPES
            or path.resolve().parent != music_dir.resolve()
            or not path.is_file()
        ):
            raise HTTPException(404, "Music not found")
        return path

    def music_tracks() -> list[dict]:
        if not music_dir.is_dir():
            return []
        tracks = []
        for path in sorted(music_dir.iterdir(), key=lambda p: p.name.lower()):
            if path.is_file() and path.suffix.lower() in MUSIC_TYPES and MUSIC_NAME.match(path.name):
                title = re.sub(r"[_]+", " ", path.stem).strip() or path.stem
                tracks.append({
                    "name": path.name,
                    "title": title,
                    "size": path.stat().st_size,
                    "url": f"/live/music/{quote(path.name)}?v={int(path.stat().st_mtime)}",
                })
        return tracks

    @app.get("/live/music/{name}")
    def live_music_file(request: Request, name: str):
        """One of the host's music files, for the live screen."""
        cfg = config()
        status, _ = live_status(request, cfg)
        if status != "open" and not admin_viewer(request):
            raise HTTPException(403, "The live screen is not open")
        path = music_file(name)
        return FileResponse(path, media_type=MUSIC_TYPES[path.suffix.lower()], headers={"Cache-Control": "private, max-age=86400"})

    @app.get("/admin/music")
    def list_music(request: Request):
        guard.require(request)
        return music_tracks()

    @app.post("/admin/music", status_code=201)
    def upload_music(request: Request, file: UploadFile = File(...)):
        """Adds a music file (MP3, M4A, OGG, WAV, FLAC) for the live screen."""
        guard.require(request)
        original = Path(file.filename or "music.mp3")
        ext = original.suffix.lower()
        if ext not in MUSIC_TYPES:
            raise HTTPException(415, "Choose a music file: MP3, M4A, AAC, OGG, OPUS, WAV or FLAC")
        if len(music_tracks()) >= MAX_TRACKS:
            raise HTTPException(409, f"There are already {MAX_TRACKS} music files; delete some first")
        data = file.file.read(settings.max_music_bytes + 1)
        if len(data) > settings.max_music_bytes:
            raise HTTPException(413, f"The file is larger than {settings.max_music_bytes // (1024 * 1024)} MB")
        if not data:
            raise HTTPException(400, "The file is empty")
        stem = re.sub(r"\s+", " ", re.sub(r"[^A-Za-z0-9 ._()-]+", "", original.stem)).strip(" .") or "music"
        stem = stem[:80]
        music_dir.mkdir(parents=True, exist_ok=True)
        name, n = f"{stem}{ext}", 2
        while (music_dir / name).exists():
            name, n = f"{stem} ({n}){ext}", n + 1
        (music_dir / name).write_bytes(data)
        return next(t for t in music_tracks() if t["name"] == name)

    @app.delete("/admin/music/{name}", status_code=204)
    def delete_music(request: Request, name: str):
        guard.require(request)
        music_file(name).unlink()
        return Response(status_code=204)

    @app.post("/live/countdown", status_code=204)
    def start_countdown(request: Request, body: CountdownIn):
        """The booth is about to take a photo: the live screen counts down with it (0 shows "Smile!")."""
        require_uploader(request)
        countdown["id"] += 1
        countdown["ends"] = time.monotonic() + body.seconds
        return Response(status_code=204)

    @app.get("/live/show")
    def live_show(request: Request):
        """What the host picked for the live screen."""
        guard.require(request)
        return picked

    @app.post("/live/show")
    def set_live_show(request: Request, body: LiveShowIn):
        """Put these photos on the live screen next. With only=true the screen keeps showing
        just these, until this is called again (an empty list goes back to all photos)."""
        guard.require(request)
        ids = []
        for photo_id in dict.fromkeys(body.ids):
            row = store.get_photo(photo_id)
            if row is not None and not row["hidden"]:  # the screen can't show a hidden photo
                ids.append(photo_id)
        picked["id"] += 1
        picked["ids"] = ids
        picked["only"] = body.only and bool(ids)
        return picked

    @app.get("/live/pulse")
    def live_pulse(request: Request):
        """Polled every second by the live screen: the booth's countdown and how many photos there are."""
        cfg = config()
        status, _ = live_status(request, cfg)
        if status != "open" and not (admin_viewer(request) and status != "off"):
            raise HTTPException(403, "The live screen is not open")
        left = countdown["ends"] - time.monotonic()
        shot = None
        # A countdown stays news for a moment after it ends, for the "Smile!".
        if cfg.live_countdown and countdown["id"] and left > -1.5:
            shot = {"id": countdown["id"], "ends_in_ms": int(left * 1000)}
        status_filter = "starred" if cfg.live_starred_only else None
        return {
            "countdown": shot,
            "total": store.count_photos([], store.active_event_id(), False, status_filter),
            "show": picked,
        }

    # ---- events ---------------------------------------------------------------
    @app.get("/event")
    def active_event(request: Request, id: int | None = None):
        """The current event's name (or event id's), for the gallery's title."""
        require_view(request)

        def make():
            row = store.get_event(event_or_active(id))
            return json.dumps({"id": row["id"], "name": row["name"]}).encode(), {}

        return answers.reply(request, ("event", id), make)

    @app.get("/events", response_model=list[EventOut])
    def list_events(request: Request):
        guard.require(request)
        return [event_out(r) for r in store.list_events()]

    @app.post("/events", response_model=EventOut, status_code=201)
    def create_event(request: Request, body: EventIn):
        """Start a new event. New photos go to it from now on."""
        guard.require(request)
        event_id = store.create_event(body.name.strip())
        return next(event_out(r) for r in store.list_events() if r["id"] == event_id)

    @app.patch("/events/{event_id}", response_model=EventOut)
    def update_event(request: Request, event_id: int, body: EventUpdate):
        guard.require(request)
        if store.get_event(event_id) is None:
            raise HTTPException(404, "Event not found")
        if body.name is not None:
            store.rename_event(event_id, body.name.strip())
        if body.active:
            store.set_active_event(event_id)
        return next(event_out(r) for r in store.list_events() if r["id"] == event_id)

    @app.delete("/events/{event_id}", status_code=204)
    def delete_event(request: Request, event_id: int):
        """Delete an event and all its photos and people."""
        guard.require(request)
        if store.get_event(event_id) is None:
            raise HTTPException(404, "Event not found")
        for photo_id, filename in store.delete_event(event_id):
            remove_photo_files(photo_id, filename)
        return Response(status_code=204)

    @app.delete("/data", status_code=204)
    def clear_all(request: Request, confirm: str = ""):
        """Delete every event, photo and person. Needs ?confirm=everything."""
        guard.require(request)
        if confirm != "everything":
            raise HTTPException(400, "Add ?confirm=everything to delete all photos and people")
        for photo_id, filename in store.clear_all():
            remove_photo_files(photo_id, filename)
        return Response(status_code=204)

    # ---- photos --------------------------------------------------------------
    @app.post("/photos", response_model=PhotoOut, status_code=201)
    def upload_photo(
        request: Request,
        response: Response,
        background: BackgroundTasks,
        file: UploadFile = File(...),
        event: int | None = None,
    ):
        """Upload a photo: needs the admin PIN, or an approved team phone's X-Device-Token."""
        device_id = require_uploader(request)
        event_id = event_or_active(event)
        data = read_upload(file)
        # The same file again (a phone sending twice, a resend after a dropout): keep one.
        digest = hashlib.sha256(data).hexdigest()
        already = store.photo_by_hash(event_id, digest)
        if already is not None:
            response.status_code = 200
            return photo_out(already)
        img = read_image(data)
        detected = detect(img)
        pending = config().approval_required

        filename = f"{uuid.uuid4().hex}.jpg"
        img.save(store.photo_dir / filename, "JPEG", quality=90)
        with store.lock:
            try:
                already = store.photo_by_hash(event_id, digest)  # sent twice at the same moment
                if already is not None:
                    (store.photo_dir / filename).unlink(missing_ok=True)
                    response.status_code = 200
                    return photo_out(already)
                photo_id = store.add_photo(
                    filename, file.filename, img.width, img.height, event_id, pending, device_id, digest
                )
                person_ids, centroids = store.centroids(event_id)
                matches = match_faces(
                    [d.embedding for d in detected], person_ids, centroids, settings.match_threshold
                )
                for d, person_id in zip(detected, matches):
                    if person_id is None:
                        person_id = store.create_person(d.embedding, event_id)
                    else:
                        store.add_to_person(person_id, d.embedding)
                    store.add_face(photo_id, person_id, d.bbox, d.score, d.embedding)
                store.db.commit()
            except Exception:
                store.db.rollback()
                (store.photo_dir / filename).unlink(missing_ok=True)
                raise
        background.add_task(make_copies, photo_id, filename, img)
        return photo_out(store.get_photo(photo_id))

    @app.get("/photos", response_model=list[PhotoOut])
    def list_photos(
        request: Request,
        limit: int = Query(50, ge=1, le=200),
        offset: int = Query(0, ge=0),
        person: list[int] = Query(default=[], description="Only photos with all of these people"),
        event: int | None = Query(None, description="Defaults to the current event"),
        id: list[int] = Query(default=[], max_length=FAVOURITES_LIMIT, description="Only these photos"),
        ids: bool = Query(False, description="Filter by id even when the list is empty"),
        include_hidden: bool = Query(False, description="Also hidden photos (needs the admin PIN)"),
        status: Literal["starred", "pending", "hidden"] | None = Query(
            None, description="Only starred photos; pending and hidden need the admin PIN"
        ),
    ):
        require_view(request)
        hidden = show_hidden(request, include_hidden or status in ("pending", "hidden"))
        event_id = event_or_active(event)
        only = id if (id or ids) else None

        def make():
            rows = store.list_photos(limit, offset, person, event_id, hidden, status, only)
            faces = store.faces_for_photos([r["id"] for r in rows])
            total = store.count_photos(person, event_id, hidden, status, only)
            return photo_list.dump_json([photo_out(r, faces[r["id"]]) for r in rows]), {"X-Total-Count": str(total)}

        key = ("photos", limit, offset, tuple(person), event_id, hidden, status, None if only is None else tuple(only))
        return answers.reply(request, key, make)

    @app.post("/photos/bulk", status_code=204)
    def bulk_photos(request: Request, body: BulkIn):
        """Hide, show, approve, star, unstar or delete many photos at once."""
        guard.require(request)
        for photo_id in body.ids:
            if store.get_photo(photo_id) is None:
                continue
            if body.action == "delete":
                delete_photo_and_files(photo_id)
            elif body.action in ("hide", "show", "approve"):
                store.set_hidden(photo_id, body.action == "hide")
            else:
                store.set_starred(photo_id, body.action == "star")
        return Response(status_code=204)

    @app.get("/photos.zip")
    def download_photos(
        request: Request,
        person: list[int] = Query(default=[], description="Only photos with all of these people"),
        event: int | None = None,
        include_hidden: bool = Query(False, description="Admins only: hidden and pending photos too"),
        status: Literal["starred"] | None = None,
        id: list[int] = Query(default=[], max_length=FAVOURITES_LIMIT, description="Only these photos"),
    ):
        """All matching photos in one zip file, newest first."""
        cfg = require_view(request)
        require_downloads(request, cfg)
        if include_hidden and not admin_viewer(request):
            raise HTTPException(401, "This needs the admin PIN")
        event_id = event_or_active(event)
        rows = store.list_photos(ZIP_LIMIT, 0, person, event_id, include_hidden, status, id or None)
        if not rows:
            raise HTTPException(404, "No photos to download")
        tmp = tempfile.NamedTemporaryFile(suffix=".zip", delete=False)
        # Photos are already JPEG-compressed: storing them is as small and much faster.
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_STORED) as z:
            for i, row in enumerate(rows, 1):
                path = store.photo_dir / row["filename"]
                if path.exists():
                    z.write(path, f"face-gallery-{i:03d}-{row['id']}.jpg")
        tmp.close()
        return FileResponse(
            tmp.name,
            media_type="application/zip",
            filename="face-gallery-photos.zip",
            background=BackgroundTask(Path(tmp.name).unlink, missing_ok=True),
        )

    @app.get("/photos/{photo_id}", response_model=PhotoOut)
    def get_photo(request: Request, photo_id: int):
        return photo_out(visible_photo(request, photo_id))

    @app.patch("/photos/{photo_id}", response_model=PhotoOut)
    def update_photo(request: Request, photo_id: int, body: PhotoUpdate):
        """Hide a photo from the gallery, show (approve) it, or star it.

        Needs the admin PIN. A team phone (X-Device-Token) may also star or hide a photo
        it uploaded itself, and show one it hid (not while the host approves photos).
        """
        if DEVICE_HEADER in request.headers and not guard.is_admin(request):
            device_id = require_uploader(request)
            row = store.get_photo(photo_id)
            if row is None or row["device_id"] != device_id:
                raise HTTPException(404, "Photo not found")
            # With approval on, only the host puts a photo in the gallery.
            if body.hidden is False and (row["pending"] or config().approval_required):
                raise HTTPException(403, "The host has to approve this photo first")
        else:
            guard.require(request)
        if store.get_photo(photo_id) is None:
            raise HTTPException(404, "Photo not found")
        if body.hidden is not None:
            store.set_hidden(photo_id, body.hidden)
        if body.starred is not None:
            store.set_starred(photo_id, body.starred)
        return photo_out(store.get_photo(photo_id))

    @app.get("/photos/{photo_id}/image")
    def photo_image(request: Request, photo_id: int, download: bool = False, v: str | None = None):
        row = visible_photo(request, photo_id)
        if download:
            require_downloads(request, config())
        return FileResponse(
            store.photo_dir / row["filename"],
            media_type="image/jpeg",
            # download=true makes browsers save the file instead of opening it
            filename=f"face-gallery-{photo_id}.jpg" if download else None,
            content_disposition_type="attachment",
            headers={"Cache-Control": image_cache(v, row["filename"], row["hidden"])},
        )

    @app.delete("/photos/{photo_id}", status_code=204)
    def delete_photo(request: Request, photo_id: int):
        guard.require(request)
        if not delete_photo_and_files(photo_id):
            raise HTTPException(404, "Photo not found")
        return Response(status_code=204)

    def save_image(img: Image.Image, path: Path, fmt: str, **options) -> None:
        # Write then rename, so a parallel request never serves a half-written file.
        tmp = path.with_suffix(f".{uuid.uuid4().hex}.tmp")
        img.save(tmp, fmt, **options)
        tmp.replace(path)

    def make_preview(photo_id: int, filename: str, size: str, webp: bool, source: Image.Image | None = None) -> Path:
        """The smaller copy of a photo, made once and kept on disk."""
        prefix, side = PREVIEW_SIDES[size]
        path = store.thumb_dir / f"{prefix}-{photo_id}.{'webp' if webp else 'jpg'}"
        if not path.exists():
            if source is None:
                with Image.open(store.photo_dir / filename) as img:
                    copy = img.convert("RGB")
            else:
                copy = source.convert("RGB")
            copy.thumbnail((side, side))
            if webp:
                save_image(copy, path, "WEBP", quality=80, method=4)
            else:
                save_image(copy, path, "JPEG", quality=82)
        return path

    def make_face_thumb(face, filename: str, source: Image.Image | None = None) -> Path:
        """A square crop around a face, made once and kept on disk."""
        # The photo's tag is in the name: face ids can be reused after a delete.
        path = store.thumb_dir / f"face-{face['id']}-{file_version(filename)}.jpg"
        if path.exists():
            return path
        img = source if source is not None else Image.open(store.photo_dir / filename)
        try:
            # Square crop around the face with some margin.
            cx, cy = (face["x1"] + face["x2"]) / 2, (face["y1"] + face["y2"]) / 2
            half = max(face["x2"] - face["x1"], face["y2"] - face["y1"]) * 0.8
            # Clamp to the photo: detected boxes can reach past its edges.
            x1 = int(min(max(0, cx - half), img.width - 1))
            y1 = int(min(max(0, cy - half), img.height - 1))
            x2 = int(max(min(img.width, cx + half), x1 + 1))
            y2 = int(max(min(img.height, cy + half), y1 + 1))
            crop = img.crop((x1, y1, x2, y2)).convert("RGB")
            crop.thumbnail((THUMB_SIZE, THUMB_SIZE))
            save_image(crop, path, "JPEG", quality=85)
        finally:
            if source is None:
                img.close()
        return path

    def make_copies(photo_id: int, filename: str, img: Image.Image) -> None:
        """Right after an upload: make the copies guests' phones and the live screen ask for,
        so the first person to look doesn't wait for them."""
        try:
            for size in ("grid", "view", "screen"):
                make_preview(photo_id, filename, size, webp=True, source=img)
            for face in store.faces_for_photo(photo_id):
                make_face_thumb(face, filename, source=img)
        except Exception:  # they are made on demand anyway
            logger.exception("Couldn't make the copies of photo %s", photo_id)

    @app.get("/photos/{photo_id}/preview")
    def photo_preview(
        request: Request,
        photo_id: int,
        size: Literal["grid", "view", "screen"] = "grid",
        v: str | None = None,
    ):
        """A smaller copy of the photo, so phones don't load full photos.

        size=grid (720 px) for grids, size=view (1280 px) for the photo viewer, size=screen
        (1920 px) for the live screen. Browsers that accept WebP get WebP (about a third smaller).
        """
        row = visible_photo(request, photo_id)
        webp = "image/webp" in request.headers.get("accept", "")
        path = make_preview(photo_id, row["filename"], size, webp)
        return FileResponse(
            path,
            media_type="image/webp" if webp else "image/jpeg",
            headers={"Cache-Control": image_cache(v, row["filename"], row["hidden"]), "Vary": "Accept"},
        )

    # ---- faces ---------------------------------------------------------------
    @app.get("/faces/{face_id}/thumb")
    def face_thumb(request: Request, face_id: int, v: str | None = None):
        require_view(request)
        face = store.get_face(face_id)
        if face is None or (face["hidden"] and not admin_viewer(request)):
            raise HTTPException(404, "Face not found")
        path = make_face_thumb(face, face["filename"])
        return FileResponse(path, media_type="image/jpeg", headers={"Cache-Control": image_cache(v, face["filename"], face["hidden"])})

    @app.patch("/faces/{face_id}", response_model=PhotoOut)
    def move_face(request: Request, face_id: int, body: FaceMove):
        """Fix who a face is: another person in the same event, or someone new."""
        guard.require(request)
        face = store.get_face(face_id)
        if face is None:
            raise HTTPException(404, "Face not found")
        if body.person_id is not None and store.person_event(body.person_id) != face["event_id"]:
            raise HTTPException(400, "That person isn't in this photo's event")
        store.move_face(face_id, body.person_id)
        return photo_out(store.get_photo(face["photo_id"]))

    @app.post("/search", response_model=SearchOut)
    def search(request: Request, file: UploadFile = File(...), event: int | None = None):
        """Who is in this selfie? The selfie is only compared, never stored."""
        require_view(request)
        event_id = event_or_active(event)
        img = read_image(file)
        faces = detect(img)
        if not faces:
            return SearchOut(person_id=None, faces_found=0)
        # The biggest face is the person holding the phone.
        face = max(faces, key=lambda d: (d.bbox[2] - d.bbox[0]) * (d.bbox[3] - d.bbox[1]))
        visible = {r["id"] for r in store.list_persons(event_id)}
        ids, centroids = store.centroids(event_id)
        best, best_sim = None, settings.match_threshold
        if ids:
            sims = centroids @ normalise(np.asarray(face.embedding)[None, :])[0]
            for pid, sim in zip(ids, sims):
                if pid in visible and sim >= best_sim:
                    best, best_sim = pid, float(sim)
        return SearchOut(person_id=best, faces_found=len(faces))

    # ---- people ----------------------------------------------------------------
    @app.get("/persons", response_model=list[PersonOut])
    def list_persons(request: Request, event: int | None = None, include_hidden: bool = False):
        require_view(request)
        hidden = show_hidden(request, include_hidden)
        event_id = event_or_active(event)

        def make():
            return person_list.dump_json([person_out(r) for r in store.list_persons(event_id, hidden)]), {}

        return answers.reply(request, ("persons", event_id, hidden), make)

    @app.get("/persons/{person_id}", response_model=PersonDetail)
    def get_person(
        request: Request,
        person_id: int,
        limit: int = Query(100, ge=1, le=500),
        offset: int = Query(0, ge=0),
        include_hidden: bool = False,
    ):
        require_view(request)
        hidden = show_hidden(request, include_hidden)
        row = store.get_person(person_id, include_hidden=hidden)
        if row is None:
            raise HTTPException(404, "Person not found")
        photos = [
            photo_out(r)
            for r in store.list_photos(limit, offset, [person_id], row["event_id"], include_hidden=hidden)
        ]
        return PersonDetail(**person_out(row).model_dump(), photos=photos)

    @app.patch("/persons/{person_id}", response_model=PersonOut)
    def rename_person(request: Request, person_id: int, body: PersonUpdate):
        guard.require(request)
        if store.get_person(person_id) is None:
            raise HTTPException(404, "Person not found")
        name = (body.name or "").strip() or None
        store.rename_person(person_id, name)
        return person_out(store.get_person(person_id))

    @app.post("/persons/{person_id}/name", status_code=204)
    def suggest_name(request: Request, person_id: int, body: NameIn):
        """A guest names their own face. It shows once an admin approves it."""
        cfg = require_view(request)
        if not cfg.guest_naming:
            raise HTTPException(403, "Naming is turned off for this gallery")
        person = store.get_person(person_id, include_hidden=False)
        if person is None:
            raise HTTPException(404, "Person not found")
        if person["name"]:
            raise HTTPException(409, "This person already has a name")
        name = " ".join(body.name.split())
        if not name:
            raise HTTPException(422, "Type a name")
        if store.count_name_suggestions(person_id) >= 5:
            raise HTTPException(429, "This face already has names waiting for the host")
        store.suggest_name(person_id, name)
        return Response(status_code=204)

    @app.get("/admin/name-suggestions")
    def list_name_suggestions(request: Request):
        guard.require(request)
        out = []
        for r in store.list_name_suggestions():
            person = store.get_person(r["person_id"])
            if person is None:
                continue
            out.append({
                "id": r["id"],
                "person_id": r["person_id"],
                "event_id": r["event_id"],
                "name": r["name"],
                "current_name": r["current_name"],
                "created_at": r["created_at"],
                "cover_url": cover_url(person),
            })
        return out

    @app.post("/admin/name-suggestions/{suggestion_id}/approve", response_model=PersonOut)
    def approve_name(request: Request, suggestion_id: int):
        guard.require(request)
        person_id = store.approve_name_suggestion(suggestion_id)
        if person_id is None:
            raise HTTPException(404, "Suggestion not found")
        return person_out(store.get_person(person_id))

    @app.delete("/admin/name-suggestions/{suggestion_id}", status_code=204)
    def reject_name(request: Request, suggestion_id: int):
        guard.require(request)
        if not store.delete_name_suggestion(suggestion_id):
            raise HTTPException(404, "Suggestion not found")
        return Response(status_code=204)

    @app.post("/persons/{person_id}/merge", response_model=PersonOut)
    def merge_person(request: Request, person_id: int, body: MergeIn = Body(...)):
        """The same person was split in two: move all of this person's faces into another."""
        guard.require(request)
        if person_id == body.into:
            raise HTTPException(400, "Choose someone else to merge with")
        source, target = store.person_event(person_id), store.person_event(body.into)
        if source is None or target is None:
            raise HTTPException(404, "Person not found")
        if source != target:
            raise HTTPException(400, "Those people are in different events")
        store.merge_persons(person_id, body.into)
        return person_out(store.get_person(body.into))

    @app.get("/admin/look-alikes", response_model=LookAlikesOut)
    def look_alikes(
        request: Request,
        event: int | None = None,
        person: int | None = None,
        limit: int = Query(30, ge=1, le=500),
    ):
        """People who may be the same person, most alike first, for the Merge faces page.

        With person: everyone else in the event, most like that person first.
        Without: pairs that look alike enough to be worth a look, leaving out
        pairs the host already said are not the same.
        """
        guard.require(request)
        event_id = event_or_active(event)
        rows = {r["id"]: r for r in store.list_persons(event_id, include_hidden=True)}
        ids, centroids = store.centroids(event_id)
        keep = [i for i, pid in enumerate(ids) if pid in rows]
        ids = [ids[i] for i in keep]
        if person is not None and person not in rows:
            raise HTTPException(404, "Person not found")
        pairs: list[tuple[float, int, int]] = []
        if len(ids) > 1:
            sims = centroids[keep] @ centroids[keep].T
            if person is not None:
                i = ids.index(person)
                pairs = [(float(sims[i, j]), person, ids[j]) for j in range(len(ids)) if j != i]
            else:
                floor = settings.match_threshold * 0.5
                dismissed = store.not_same_pairs(event_id)
                iu, ju = np.triu_indices(len(ids), k=1)
                for i, j in zip(iu.tolist(), ju.tolist()):
                    score = float(sims[i, j])
                    a, b = min(ids[i], ids[j]), max(ids[i], ids[j])
                    if score >= floor and (a, b) not in dismissed:
                        pairs.append((score, a, b))
        pairs.sort(key=lambda t: -t[0])
        pairs = pairs[:limit]
        wanted = {pid for _, a, b in pairs for pid in (a, b)}
        people = {
            pid: LookAlike(
                **person_out(rows[pid]).model_dump(),
                faces=[f"/faces/{f['id']}/thumb?v={file_version(f['filename'])}" for f in store.sample_faces(pid)],
            )
            for pid in wanted
        }
        return LookAlikesOut(
            people=people,
            pairs=[LookAlikePair(a=a, b=b, score=round(max(0.0, score), 3)) for score, a, b in pairs],
        )

    @app.post("/admin/look-alikes/not-same", status_code=204)
    def not_same(request: Request, body: NotSameIn):
        """The host says these two are different people: stop suggesting them."""
        guard.require(request)
        if body.a == body.b:
            raise HTTPException(400, "Choose two different people")
        ea, eb = store.person_event(body.a), store.person_event(body.b)
        if ea is None or eb is None:
            raise HTTPException(404, "Person not found")
        store.mark_not_same(body.a, body.b)
        return Response(status_code=204)

    @app.delete("/persons/{person_id}", status_code=204)
    def delete_person(request: Request, person_id: int):
        """Delete a person and every photo they are in, including group photos."""
        guard.require(request)
        with store.lock:
            if store.get_person(person_id) is None:
                raise HTTPException(404, "Person not found")
            for photo_id in store.photo_ids_for_person(person_id):
                filename = store.delete_photo(photo_id)
                if filename is not None:
                    remove_photo_files(photo_id, filename)
        return Response(status_code=204)

    return app
