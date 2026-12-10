"""facegallery API: upload photos, find faces, group photos by person.

Run from the server/ folder:
    uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000
"""
import io
import tempfile
import uuid
import zipfile
from pathlib import Path

import numpy as np
import segno
from fastapi import Body, FastAPI, File, HTTPException, Query, Request, Response, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from PIL import Image, ImageOps, UnidentifiedImageError
from pydantic import BaseModel, Field
from starlette.background import BackgroundTask

from .auth import PinGuard
from .config import Settings
from .faces import FaceEngine, InsightFaceEngine
from .grouping import match_faces, normalise
from .store import Store

THUMB_SIZE = 256
PREVIEW_SIZE = 720
ZIP_LIMIT = 1000
STATIC_DIR = Path(__file__).parent / "static"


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
    width: int
    height: int
    created_at: str
    hidden: bool
    faces: list[FaceOut]


class PersonOut(BaseModel):
    id: int
    name: str | None
    face_count: int
    photo_count: int
    cover_url: str


class PersonDetail(PersonOut):
    photos: list[PhotoOut]


class PersonUpdate(BaseModel):
    name: str | None


class MergeIn(BaseModel):
    into: int = Field(description="The person who keeps all the faces")


class FaceMove(BaseModel):
    person_id: int | None = Field(description="Who the face is; null for someone new")


class PhotoUpdate(BaseModel):
    hidden: bool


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
    guard = PinGuard(settings.admin_pin)

    app = FastAPI(title="facegallery", version="0.2.0")
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_methods=["*"],
        allow_headers=["*"],
        expose_headers=["X-Total-Count", "Content-Disposition"],
    )
    app.state.store = store
    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

    # ---- helpers ----------------------------------------------------------
    def photo_out(row) -> PhotoOut:
        return PhotoOut(
            id=row["id"],
            event_id=row["event_id"],
            url=f"/photos/{row['id']}/image",
            width=row["width"],
            height=row["height"],
            created_at=row["created_at"],
            hidden=bool(row["hidden"]),
            faces=[
                FaceOut(
                    id=f["id"],
                    person_id=f["person_id"],
                    bbox=[f["x1"], f["y1"], f["x2"], f["y2"]],
                    score=f["score"],
                    thumb_url=f"/faces/{f['id']}/thumb",
                )
                for f in store.faces_for_photo(row["id"])
            ],
        )

    def person_out(row) -> PersonOut:
        return PersonOut(
            id=row["id"],
            name=row["name"],
            face_count=row["face_count"],
            photo_count=row["photo_count"],
            cover_url=f"/faces/{row['cover_face_id']}/thumb",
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
        row = store.get_photo(photo_id)
        if row is None or (row["hidden"] and not guard.is_admin(request)):
            raise HTTPException(404, "Photo not found")
        return row

    def read_image(file: UploadFile) -> Image.Image:
        data = file.file.read(settings.max_upload_bytes + 1)
        if len(data) > settings.max_upload_bytes:
            raise HTTPException(413, f"Photo is larger than {settings.max_upload_bytes // (1024 * 1024)} MB")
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

    def remove_photo_files(photo_id: int, filename: str) -> None:
        (store.photo_dir / filename).unlink(missing_ok=True)
        (store.thumb_dir / f"photo-{photo_id}.jpg").unlink(missing_ok=True)

    # ---- pages --------------------------------------------------------------
    @app.get("/", include_in_schema=False)
    def gallery():
        # The guest gallery: faces as filters, new photos appear on their own.
        return FileResponse(STATIC_DIR / "gallery.html", media_type="text/html")

    @app.get("/live", include_in_schema=False)
    def live():
        # A slideshow of the newest photos, for a screen next to the booth.
        return FileResponse(STATIC_DIR / "live.html", media_type="text/html")

    @app.get("/gallery-qr.svg", include_in_schema=False)
    def gallery_qr(request: Request, dark: str = "26332E", light: str = "F8FAF9"):
        """QR code for the gallery, at the address this request came to."""
        colour = lambda v: f"#{v}" if len(v) in (3, 6) and all(c in "0123456789abcdefABCDEF" for c in v) else None
        buf = io.BytesIO()
        segno.make(str(request.base_url), error="m").save(
            buf, kind="svg", scale=10, border=0, dark=colour(dark) or "#26332E", light=colour(light)
        )
        return Response(buf.getvalue(), media_type="image/svg+xml")

    # ---- status ------------------------------------------------------------
    @app.get("/health")
    def health():
        return {"status": "ok", "pin_required": guard.required}

    @app.get("/admin", status_code=204)
    def check_pin(request: Request):
        """204 when the request's PIN is right (or no PIN is set), else 401."""
        guard.require(request)
        return Response(status_code=204)

    # ---- events ---------------------------------------------------------------
    @app.get("/event")
    def active_event():
        """The current event's name, for the gallery's title."""
        row = store.get_event(store.active_event_id())
        return {"id": row["id"], "name": row["name"]}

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
    def upload_photo(request: Request, file: UploadFile = File(...), event: int | None = None):
        guard.require(request)
        event_id = event_or_active(event)
        img = read_image(file)
        detected = detect(img)

        filename = f"{uuid.uuid4().hex}.jpg"
        img.save(store.photo_dir / filename, "JPEG", quality=90)
        with store.lock:
            try:
                photo_id = store.add_photo(filename, file.filename, img.width, img.height, event_id)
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
        return photo_out(store.get_photo(photo_id))

    @app.get("/photos", response_model=list[PhotoOut])
    def list_photos(
        request: Request,
        response: Response,
        limit: int = Query(50, ge=1, le=200),
        offset: int = Query(0, ge=0),
        person: list[int] = Query(default=[], description="Only photos with all of these people"),
        event: int | None = Query(None, description="Defaults to the current event"),
        include_hidden: bool = Query(False, description="Also hidden photos (needs the admin PIN)"),
    ):
        hidden = show_hidden(request, include_hidden)
        event_id = event_or_active(event)
        response.headers["X-Total-Count"] = str(store.count_photos(person, event_id, hidden))
        return [photo_out(r) for r in store.list_photos(limit, offset, person, event_id, hidden)]

    @app.get("/photos.zip")
    def download_photos(
        request: Request,
        person: list[int] = Query(default=[], description="Only photos with all of these people"),
        event: int | None = None,
    ):
        """All matching photos in one zip file, newest first."""
        event_id = event_or_active(event)
        rows = store.list_photos(ZIP_LIMIT, 0, person, event_id, include_hidden=False)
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
        """Hide a photo from the gallery, or show it again."""
        guard.require(request)
        if store.get_photo(photo_id) is None:
            raise HTTPException(404, "Photo not found")
        store.set_hidden(photo_id, body.hidden)
        return photo_out(store.get_photo(photo_id))

    @app.get("/photos/{photo_id}/image")
    def photo_image(request: Request, photo_id: int, download: bool = False):
        row = visible_photo(request, photo_id)
        return FileResponse(
            store.photo_dir / row["filename"],
            media_type="image/jpeg",
            # download=true makes browsers save the file instead of opening it
            filename=f"face-gallery-{photo_id}.jpg" if download else None,
            content_disposition_type="attachment",
            headers={"Cache-Control": "private, no-cache"},
        )

    @app.delete("/photos/{photo_id}", status_code=204)
    def delete_photo(request: Request, photo_id: int):
        guard.require(request)
        with store.lock:
            filename = store.delete_photo(photo_id)
        if filename is None:
            raise HTTPException(404, "Photo not found")
        remove_photo_files(photo_id, filename)
        return Response(status_code=204)

    @app.get("/photos/{photo_id}/preview")
    def photo_preview(request: Request, photo_id: int):
        """A small copy for the gallery grid, so guests' phones don't load full photos."""
        row = visible_photo(request, photo_id)
        path = store.thumb_dir / f"photo-{photo_id}.jpg"
        if not path.exists():
            with Image.open(store.photo_dir / row["filename"]) as img:
                img = img.convert("RGB")
                img.thumbnail((PREVIEW_SIZE, PREVIEW_SIZE))
                tmp = path.with_suffix(f".{uuid.uuid4().hex}.tmp")
                img.save(tmp, "JPEG", quality=82)
                tmp.replace(path)
        # no-cache: browsers check back, so a photo hidden later stops showing.
        return FileResponse(path, media_type="image/jpeg", headers={"Cache-Control": "private, no-cache"})

    # ---- faces ---------------------------------------------------------------
    @app.get("/faces/{face_id}/thumb")
    def face_thumb(request: Request, face_id: int):
        face = store.get_face(face_id)
        if face is None or (face["hidden"] and not guard.is_admin(request)):
            raise HTTPException(404, "Face not found")
        path = store.thumb_dir / f"{face_id}.jpg"
        if not path.exists():
            with Image.open(store.photo_dir / face["filename"]) as img:
                # Square crop around the face with some margin.
                cx, cy = (face["x1"] + face["x2"]) / 2, (face["y1"] + face["y2"]) / 2
                half = max(face["x2"] - face["x1"], face["y2"] - face["y1"]) * 0.8
                # Clamp to the photo: detected boxes can reach past its edges.
                x1 = int(min(max(0, cx - half), img.width - 1))
                y1 = int(min(max(0, cy - half), img.height - 1))
                x2 = int(max(min(img.width, cx + half), x1 + 1))
                y2 = int(max(min(img.height, cy + half), y1 + 1))
                crop = img.crop((x1, y1, x2, y2))
                crop.thumbnail((THUMB_SIZE, THUMB_SIZE))
                # Write then rename, so a parallel request never serves a half-written file.
                tmp = path.with_suffix(f".{uuid.uuid4().hex}.tmp")
                crop.save(tmp, "JPEG", quality=85)
                tmp.replace(path)
        return FileResponse(path, media_type="image/jpeg", headers={"Cache-Control": "private, no-cache"})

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
    def search(file: UploadFile = File(...), event: int | None = None):
        """Who is in this selfie? The selfie is only compared, never stored."""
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
        hidden = show_hidden(request, include_hidden)
        return [person_out(r) for r in store.list_persons(event_or_active(event), hidden)]

    @app.get("/persons/{person_id}", response_model=PersonDetail)
    def get_person(
        request: Request,
        person_id: int,
        limit: int = Query(100, ge=1, le=500),
        offset: int = Query(0, ge=0),
        include_hidden: bool = False,
    ):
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
