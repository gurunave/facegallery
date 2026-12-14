"""Settings read from environment variables."""
import os
from dataclasses import dataclass, field
from pathlib import Path


@dataclass(frozen=True)
class Settings:
    data_dir: Path = field(default_factory=lambda: Path(os.getenv("DATA_DIR", Path(__file__).resolve().parent.parent / "data")))
    face_model: str = field(default_factory=lambda: os.getenv("FACE_MODEL", "buffalo_l"))
    # Cosine similarity a face needs with a person's average face to join that person.
    match_threshold: float = field(default_factory=lambda: float(os.getenv("FACE_MATCH_THRESHOLD", "0.5")))
    # Faces whose detector score is below this are ignored (blurry, side-on, false positives).
    min_face_score: float = field(default_factory=lambda: float(os.getenv("FACE_MIN_SCORE", "0.6")))
    max_upload_bytes: int = field(default_factory=lambda: int(os.getenv("MAX_UPLOAD_MB", "20")) * 1024 * 1024)
    # Music files the host uploads for the live screen.
    max_music_bytes: int = field(default_factory=lambda: int(os.getenv("MAX_MUSIC_MB", "40")) * 1024 * 1024)
    # Uploaded photos are downscaled so the longest side is at most this many pixels.
    max_image_side: int = field(default_factory=lambda: int(os.getenv("MAX_IMAGE_SIDE", "2048")))
    # When set, uploading and every change (delete, rename, hide, events) needs
    # this PIN in the X-Admin-Pin header. Viewing stays open to guests.
    admin_pin: str = field(default_factory=lambda: os.getenv("ADMIN_PIN", "").strip())
    cors_origins: list[str] = field(default_factory=lambda: os.getenv("CORS_ORIGINS", "*").split(","))
