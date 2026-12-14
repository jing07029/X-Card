"""Shared paths and limits; importing configuration never creates directories."""

from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT_DIR / "data"
UPLOADS_DIR = DATA_DIR / "uploads"
CARD_FACES_UPLOAD_DIR = UPLOADS_DIR / "card_faces"
DB_PATH = DATA_DIR / "xcard.db"
PRESETS_DIR = ROOT_DIR / "presets" / "rules"
STATIC_DIR = ROOT_DIR / "static"
BASE_DECK_DIR = STATIC_DIR / "assets" / "base_deck"
STARRY_CATGIRL_DECK_DIR = STATIC_DIR / "assets" / "gemini_starry_catgirl"
SERVER_HOST = HOST = "0.0.0.0"
SERVER_PORT = PORT = 8000
MAX_UPLOAD_SIZE = 5 * 1024 * 1024
MAX_IMAGE_PIXELS = 25_000_000
ALLOWED_IMAGE_FORMATS = ("PNG", "JPG", "JPEG", "WEBP", "GIF")
CARD_FACE_MAX_SIZE = (600, 800)
CARD_FACE_OUTPUT_FORMAT = "WEBP"
CARD_FACE_QUALITY = 88
AVATARS_UPLOAD_DIR = UPLOADS_DIR / "avatars"
AVATAR_SIZE = (256, 256)
