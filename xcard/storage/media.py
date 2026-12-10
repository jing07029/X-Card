"""Bounded raster uploads, normalized to WebP with safe local paths."""

from io import BytesIO
from pathlib import Path
import re
import shutil
import warnings
from urllib.parse import urlsplit
from uuid import uuid4

from PIL import Image, ImageOps, UnidentifiedImageError

from xcard.config import (
    ALLOWED_IMAGE_FORMATS,
    CARD_FACE_MAX_SIZE,
    CARD_FACE_QUALITY,
    MAX_UPLOAD_SIZE,
)
from xcard.models.cards import CARD_KINDS
from xcard.storage.database import Database

_PACK_ID = re.compile(r"^[a-zA-Z0-9_-]{1,64}$")


def _pack_path(pack_id: str, uploads_root: Path) -> Path:
    if not _PACK_ID.fullmatch(pack_id):
        raise ValueError("Invalid pack ID")
    root = Path(uploads_root).resolve()
    path = root / pack_id
    if path.is_symlink() or path.resolve().parent != root:
        raise ValueError("Pack path escapes the uploads directory")
    return path


def _face_path(
    pack_id: str, card_kind: str, uploads_root: Path, *, url: str | None = None
) -> Path:
    if card_kind not in CARD_KINDS:
        raise ValueError("Unknown card kind")
    directory = _pack_path(pack_id, uploads_root)
    filename = f"{card_kind}.webp"
    if url is not None:
        parsed = urlsplit(url)
        prefix = f"/uploads/card_faces/{pack_id}/"
        if (
            parsed.scheme
            or parsed.netloc
            or parsed.fragment
            or not parsed.path.startswith(prefix)
            or not re.fullmatch(
                rf"{re.escape(card_kind)}(?:_[0-9a-f]{{12}})?\.webp",
                parsed.path[len(prefix) :],
            )
        ):
            raise ValueError("URL is not a local face for this pack and kind")
        filename = parsed.path[len(prefix) :]
    path = directory / filename
    if path.is_symlink() or path.resolve().parent != directory.resolve():
        raise ValueError("Card face path escapes its pack")
    return path


def save_card_face_image(
    pack_id: str, card_kind: str, raw_bytes: bytes, uploads_root: Path
) -> str:
    url = f"/uploads/card_faces/{pack_id}/{card_kind}_{uuid4().hex[:12]}.webp"
    path = _face_path(pack_id, card_kind, uploads_root, url=url)
    if len(raw_bytes) > MAX_UPLOAD_SIZE:
        raise ValueError("Image upload exceeds 5 MB")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(BytesIO(raw_bytes)) as probe:
                if probe.format not in ALLOWED_IMAGE_FORMATS:
                    raise ValueError("Unsupported image format")
                probe.verify()
            with Image.open(BytesIO(raw_bytes)) as source:
                # Animated inputs deliberately use the first frame.
                source.seek(0)
                oriented = ImageOps.exif_transpose(source)
                try:
                    alpha = (
                        "A" in oriented.getbands() or "transparency" in oriented.info
                    )
                    image = oriented.convert("RGBA" if alpha else "RGB")
                finally:
                    oriented.close()
                with image:
                    image.thumbnail(CARD_FACE_MAX_SIZE, Image.Resampling.LANCZOS)
                    buffer = BytesIO()
                    image.save(buffer, format="WEBP", quality=CARD_FACE_QUALITY)
                    output = buffer.getvalue()
    except (
        UnidentifiedImageError,
        OSError,
        SyntaxError,
        Image.DecompressionBombError,
        Image.DecompressionBombWarning,
    ) as exc:
        raise ValueError("Invalid or unsafe image") from exc
    path.parent.mkdir(parents=True, exist_ok=True)
    # Exclusive creation also protects an existing file if a version ID collides.
    handle = path.open("xb")
    try:
        with handle:
            handle.write(output)
    except BaseException:
        path.unlink(missing_ok=True)
        raise
    return url


def delete_card_face_image(
    pack_id: str, card_kind: str, uploads_root: Path, *, url: str | None = None
) -> None:
    """Delete exactly one face; omitting URL addresses a legacy unversioned file."""
    _face_path(pack_id, card_kind, uploads_root, url=url).unlink(missing_ok=True)


def _delete_previous_face(
    pack_id: str, card_kind: str, url: str | None, uploads_root: Path
) -> None:
    if url is None:
        return
    try:
        path = _face_path(pack_id, card_kind, uploads_root, url=url)
    except ValueError:
        # DB mappings may reference built-in, external, or otherwise unmanaged media.
        return
    path.unlink(missing_ok=True)


def save_pack_card_face(
    db: Database, pack_id: str, card_kind: str, raw_bytes: bytes, uploads_root: Path
) -> dict:
    """Persist a new version before committing its mapping; roll back failed writes."""
    url = save_card_face_image(pack_id, card_kind, raw_bytes, uploads_root)
    try:
        pack, previous = db.set_card_face(pack_id, card_kind, url, return_previous=True)
    except BaseException:
        delete_card_face_image(pack_id, card_kind, uploads_root, url=url)
        raise
    if previous != url:
        _delete_previous_face(pack_id, card_kind, previous, uploads_root)
    return pack


def remove_pack_card_face(
    db: Database, pack_id: str, card_kind: str, uploads_root: Path
) -> dict:
    """Commit removal before deleting media so a DB failure keeps the face intact."""
    _face_path(pack_id, card_kind, uploads_root)
    pack, previous = db.delete_card_face(pack_id, card_kind, return_previous=True)
    _delete_previous_face(pack_id, card_kind, previous, uploads_root)
    return pack


def delete_pack_media(pack_id: str, uploads_root: Path) -> None:
    path = _pack_path(pack_id, uploads_root)
    if path.exists():
        shutil.rmtree(path)
