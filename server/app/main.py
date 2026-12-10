"""facegallery API: upload photos, find faces, group photos by person.

Run from the server/ folder:
    uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000
"""
import io
import uuid
from pathlib import Path

import numpy as np
from fastapi import FastAPI, File, HTTPException, Query, Response, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from PIL import Image, ImageOps, UnidentifiedImageError
from pydantic import BaseModel

from .config import Settings
from .faces import FaceEngine, InsightFaceEngine
from .grouping import match_faces
from .store import Store

THUMB_SIZE = 256
PREVIEW_SIZE = 720
STATIC_DIR = Path(__file__).parent / "static"


class FaceOut(BaseModel):
    id: int
    person_id: int
    bbox: list[float]
    score: float
    thumb_url: str


class PhotoOut(BaseModel):
    id: int
    url: str
    width: int
    height: int
    created_at: str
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


def create_app(settings: Settings | None = None, engine: FaceEngine | None = None) -> FastAPI:
    settings = settings or Settings()
    engine = engine or InsightFaceEngine(settings.face_model)
    store = Store(settings.data_dir)

    app = FastAPI(title="facegallery", version="0.1.0")
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_methods=["*"],
        allow_headers=["*"],
        expose_headers=["X-Total-Count"],
    )
    app.state.store = store

    def photo_out(row) -> PhotoOut:
        return PhotoOut(
            id=row["id"],
            url=f"/photos/{row['id']}/image",
            width=row["width"],
            height=row["height"],
            created_at=row["created_at"],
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

    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

    @app.get("/", include_in_schema=False)
    def gallery():
        # The guest gallery: faces as filters, new photos appear on their own.
        return FileResponse(STATIC_DIR / "gallery.html", media_type="text/html")

    def remove_photo_files(photo_id: int, filename: str) -> None:
        (store.photo_dir / filename).unlink(missing_ok=True)
        (store.thumb_dir / f"photo-{photo_id}.jpg").unlink(missing_ok=True)

    @app.get("/health")
    def health():
        return {"status": "ok"}

    @app.post("/photos", response_model=PhotoOut, status_code=201)
    def upload_photo(file: UploadFile = File(...)):
        data = file.file.read(settings.max_upload_bytes + 1)
        if len(data) > settings.max_upload_bytes:
            raise HTTPException(413, f"Photo is larger than {settings.max_upload_bytes // (1024 * 1024)} MB")
        try:
            img = Image.open(io.BytesIO(data))
            img = ImageOps.exif_transpose(img).convert("RGB")  # phone photos carry their rotation in EXIF
        except (UnidentifiedImageError, OSError):
            raise HTTPException(400, "The file is not an image")
        img.thumbnail((settings.max_image_side, settings.max_image_side))

        detected = [
            d for d in engine.detect(np.asarray(img)[:, :, ::-1].copy())  # RGB -> BGR
            if d.score >= settings.min_face_score
        ]

        filename = f"{uuid.uuid4().hex}.jpg"
        img.save(store.photo_dir / filename, "JPEG", quality=90)
        with store.lock:
            try:
                photo_id = store.add_photo(filename, file.filename, img.width, img.height)
                person_ids, centroids = store.centroids()
                matches = match_faces(
                    [d.embedding for d in detected], person_ids, centroids, settings.match_threshold
                )
                for d, person_id in zip(detected, matches):
                    if person_id is None:
                        person_id = store.create_person(d.embedding)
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
        response: Response,
        limit: int = Query(50, ge=1, le=200),
        offset: int = Query(0, ge=0),
        person: list[int] = Query(default=[], description="Only photos with all of these people"),
    ):
        response.headers["X-Total-Count"] = str(store.count_photos(person))
        return [photo_out(r) for r in store.list_photos(limit, offset, person_ids=person)]

    @app.get("/photos/{photo_id}", response_model=PhotoOut)
    def get_photo(photo_id: int):
        row = store.get_photo(photo_id)
        if row is None:
            raise HTTPException(404, "Photo not found")
        return photo_out(row)

    @app.get("/photos/{photo_id}/image")
    def photo_image(photo_id: int, download: bool = False):
        row = store.get_photo(photo_id)
        if row is None:
            raise HTTPException(404, "Photo not found")
        return FileResponse(
            store.photo_dir / row["filename"],
            media_type="image/jpeg",
            # download=true makes browsers save the file instead of opening it
            filename=f"face-gallery-{photo_id}.jpg" if download else None,
            content_disposition_type="attachment",
        )

    @app.delete("/photos/{photo_id}", status_code=204)
    def delete_photo(photo_id: int):
        with store.lock:
            filename = store.delete_photo(photo_id)
        if filename is None:
            raise HTTPException(404, "Photo not found")
        remove_photo_files(photo_id, filename)
        return Response(status_code=204)

    @app.get("/photos/{photo_id}/preview")
    def photo_preview(photo_id: int):
        """A small copy for the gallery grid, so guests' phones don't load full photos."""
        row = store.get_photo(photo_id)
        if row is None:
            raise HTTPException(404, "Photo not found")
        path = store.thumb_dir / f"photo-{photo_id}.jpg"
        if not path.exists():
            with Image.open(store.photo_dir / row["filename"]) as img:
                img = img.convert("RGB")
                img.thumbnail((PREVIEW_SIZE, PREVIEW_SIZE))
                tmp = path.with_suffix(f".{uuid.uuid4().hex}.tmp")
                img.save(tmp, "JPEG", quality=82)
                tmp.replace(path)
        return FileResponse(path, media_type="image/jpeg", headers={"Cache-Control": "public, max-age=86400"})

    @app.get("/faces/{face_id}/thumb")
    def face_thumb(face_id: int):
        path = store.thumb_dir / f"{face_id}.jpg"
        if not path.exists():
            face = store.get_face(face_id)
            if face is None:
                raise HTTPException(404, "Face not found")
            with Image.open(store.photo_dir / face["filename"]) as img:
                # Square crop around the face with some margin.
                cx, cy = (face["x1"] + face["x2"]) / 2, (face["y1"] + face["y2"]) / 2
                half = max(face["x2"] - face["x1"], face["y2"] - face["y1"]) * 0.8
                # Clamp to the photo: detected boxes can reach past its edges.
                x1 = int(min(max(0, cx - half), img.width - 1))
                y1 = int(min(max(0, cy - half), img.height - 1))
                x2 = int(max(min(img.width, cx + half), x1 + 1))
                y2 = int(max(min(img.height, cy + half), y1 + 1))
                box = (x1, y1, x2, y2)
                crop = img.crop(box)
                crop.thumbnail((THUMB_SIZE, THUMB_SIZE))
                # Write then rename, so a parallel request never serves a half-written file.
                tmp = path.with_suffix(f".{uuid.uuid4().hex}.tmp")
                crop.save(tmp, "JPEG", quality=85)
                tmp.replace(path)
        return FileResponse(path, media_type="image/jpeg")

    @app.get("/persons", response_model=list[PersonOut])
    def list_persons():
        return [person_out(r) for r in store.list_persons()]

    @app.get("/persons/{person_id}", response_model=PersonDetail)
    def get_person(person_id: int, limit: int = Query(100, ge=1, le=500), offset: int = Query(0, ge=0)):
        row = store.get_person(person_id)
        if row is None:
            raise HTTPException(404, "Person not found")
        photos = [photo_out(r) for r in store.list_photos(limit, offset, person_ids=[person_id])]
        return PersonDetail(**person_out(row).model_dump(), photos=photos)

    @app.delete("/persons/{person_id}", status_code=204)
    def delete_person(person_id: int):
        """Delete a person and every photo they are in, including group photos."""
        with store.lock:
            if store.get_person(person_id) is None:
                raise HTTPException(404, "Person not found")
            for photo_id in store.photo_ids_for_person(person_id):
                filename = store.delete_photo(photo_id)
                if filename is not None:
                    remove_photo_files(photo_id, filename)
        return Response(status_code=204)

    @app.patch("/persons/{person_id}", response_model=PersonOut)
    def rename_person(person_id: int, body: PersonUpdate):
        if store.get_person(person_id) is None:
            raise HTTPException(404, "Person not found")
        name = (body.name or "").strip() or None
        store.rename_person(person_id, name)
        return person_out(store.get_person(person_id))

    return app

