from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from io import BytesIO
from pathlib import Path
import sqlite3
from urllib.parse import urlsplit
from xml.etree import ElementTree

from PIL import Image
import pytest

from conftest import ROOT, load_rule
from xcard.config import MAX_UPLOAD_SIZE
from xcard.models.cards import CARD_KINDS
from xcard.models.rules import RuleDefinition
from xcard.storage.database import Database
from xcard.storage.media import (
    delete_card_face_image,
    delete_pack_media,
    save_card_face_image,
)


@pytest.fixture
def db(tmp_path):
    with Database(tmp_path / "xcard.db") as database:
        yield database


def image_bytes(fmt="PNG", size=(90, 120), mode="RGB", **kwargs):
    with Image.new(mode, size, "red") as image:
        output = BytesIO()
        image.save(output, format=fmt, **kwargs)
        return output.getvalue()


def face_path(root, pack_id, url):
    return root / pack_id / Path(urlsplit(url).path).name


def test_presets_seeding_idempotent_and_preserves_stats(db):
    directory = ROOT / "presets" / "rules"
    assert db.seed_official_presets(directory) == 3
    before = db.get_rule("doudizhu")
    db.like_rule("doudizhu")
    db.download_rule("doudizhu")
    db.seed_official_presets(directory.parent)
    assert db.list_rules()["total"] == 3
    after = db.get_rule("doudizhu")
    assert after["likes"] == after["downloads"] == 1
    assert after["created_at"] == before["created_at"]
    assert after["is_official"]
    for entry in db.list_rules()["items"]:
        RuleDefinition.model_validate(entry["rule_definition"])


def test_publish_filter_search_sort_like_download(db):
    db.seed_official_presets(ROOT / "presets" / "rules")
    published = db.publish_rule(
        load_rule("free_sandbox"),
        name="Friends 100%",
        author="Alice",
        description="A friendly table",
        tags=["party", "custom"],
    )
    rule_id = published["id"]
    assert rule_id != "free_sandbox" and not published["is_official"]
    assert published["rule_definition"]["id"] == rule_id
    assert db.list_rules(q="ALICE")["total"] == 1
    assert db.list_rules(q="friendly")["total"] == 1
    assert db.list_rules(q="100%")["total"] == 1
    assert db.list_rules(q="' OR 1=1 --")["total"] == 0
    assert db.list_rules(q="_")["total"] == 0
    filtered = db.list_rules(
        dealing_mode="manual_draw", judging_mode="manual_judge", players=4, tag="party"
    )
    assert [r["id"] for r in filtered["items"]] == [rule_id]
    assert db.list_rules(tag="part")["total"] == 0
    assert db.list_rules(player_count=2, judging_mode="auto_judge")["total"] == 1
    assert db.like_rule(rule_id) == {"id": rule_id, "likes": 1}
    assert db.list_rules(sort="popular")["items"][0]["id"] == rule_id
    downloaded = db.download_rule(rule_id)
    assert downloaded["name"] == "Friends 100%"
    assert db.list_rules(sort="downloads")["items"][0]["id"] == rule_id
    paginated = db.list_rules(limit=1, offset=1)
    assert len(paginated["items"]) == 1 and paginated["total"] == 4
    normalized = RuleDefinition.model_validate(downloaded)
    normalized.name = "Updated"
    assert db.update_rule(rule_id, normalized)["name"] == "Updated"
    db.delete_rule(rule_id)
    with pytest.raises(KeyError):
        db.get_rule(rule_id)


def test_invalid_queries_missing_entries_and_official_protection(db):
    db.seed_official_presets(ROOT / "presets" / "rules")
    for query in (
        {"sort": "injected"},
        {"limit": 0},
        {"offset": -1},
        {"players": 5},
        {"players": 2, "player_count": 3},
        {"judging_mode": "bad"},
        {"dealing_mode": "bad"},
    ):
        with pytest.raises(ValueError):
            db.list_rules(**query)
    for method in (db.get_rule, db.like_rule, db.download_rule, db.delete_rule):
        with pytest.raises(KeyError):
            method("missing")
    with pytest.raises(ValueError):
        db.delete_rule("doudizhu")
    with pytest.raises(ValueError):
        db.update_rule("doudizhu", load_rule("run_fast"))
    with pytest.raises(ValueError):
        db.publish_rule({"name": "Invalid"})


def test_seed_validates_batch_before_writes(db, tmp_path):
    directory = tmp_path / "presets"
    directory.mkdir()
    (directory / "a.json").write_text(
        load_rule("run_fast").model_dump_json(), encoding="utf-8"
    )
    (directory / "b.json").write_text('{"name":"broken"}', encoding="utf-8")
    with pytest.raises(ValueError):
        db.seed_official_presets(directory)
    assert db.list_rules()["total"] == 0


def test_wal_persistence_threaded_counters_and_context_close(tmp_path):
    path = tmp_path / "persist.db"
    with Database(path) as database:
        entry = database.publish_rule(load_rule("run_fast"))
        with ThreadPoolExecutor(max_workers=4) as executor:
            list(executor.map(lambda _: database.like_rule(entry["id"]), range(40)))
        assert database.get_rule(entry["id"])["likes"] == 40
        with closing(sqlite3.connect(path)) as connection:
            assert connection.execute("PRAGMA journal_mode").fetchone()[0] == "wal"
    with pytest.raises(ValueError, match="closed"):
        database.list_rules()
    database.close()
    with Database(path) as reopened:
        assert reopened.get_rule(entry["id"])["likes"] == 40


@pytest.mark.parametrize("pack_id", ["base", "gemini_starry_catgirl"])
def test_builtin_pack_immutable(db, pack_id):
    with pytest.raises(ValueError):
        db.update_card_face_pack(pack_id, name="Edited")
    with pytest.raises(ValueError):
        db.set_card_face(pack_id, "A", "x")
    with pytest.raises(ValueError):
        db.delete_card_face(pack_id, "A")
    with pytest.raises(ValueError):
        db.delete_card_face_pack(pack_id)


def test_pack_crud_and_virtual_base(db):
    base = db.list_card_face_packs()[0]
    assert base["id"] == "base" and set(base["faces"]) == set(CARD_KINDS)
    base["faces"].clear()
    assert len(db.get_card_face_pack("base")["faces"]) == 15
    pack = db.create_card_face_pack("Studio", "Artist")
    assert not pack["faces"] and len(db.list_card_face_packs()) == 3
    assert db.update_card_face_pack(pack["id"], name="New", author="B")["name"] == "New"
    assert db.set_card_face(pack["id"], "A", "/uploads/a.webp")["faces"] == {
        "A": "/uploads/a.webp"
    }
    assert not db.delete_card_face(pack["id"], "A")["faces"]
    assert not db.delete_card_face(pack["id"], "A")["faces"]
    for action in (
        lambda: db.create_card_face_pack(" "),
        lambda: db.set_card_face(pack["id"], "X", "url"),
        lambda: db.update_card_face_pack(pack["id"], faces={"X": "url"}),
    ):
        with pytest.raises(ValueError):
            action()
    db.delete_card_face_pack(pack["id"])
    assert [p["id"] for p in db.list_card_face_packs()] == ["base", "gemini_starry_catgirl"]
    with pytest.raises(KeyError):
        db.get_card_face_pack(pack["id"])


@pytest.mark.parametrize("kind", CARD_KINDS)
@pytest.mark.parametrize("fmt", ["PNG", "JPEG", "WEBP", "GIF"])
def test_upload_formats_kinds_and_pack_integration(db, tmp_path, kind, fmt):
    pack = db.create_card_face_pack("Test")
    url = save_card_face_image(pack["id"], kind, image_bytes(fmt), tmp_path)
    assert url.startswith(f"/uploads/card_faces/{pack['id']}/{kind}_")
    assert url.endswith(".webp")
    assert db.set_card_face(pack["id"], kind, url)["faces"][kind] == url
    path = face_path(tmp_path, pack["id"], url)
    with Image.open(path) as image:
        assert image.format == "WEBP" and image.size == (90, 120)
    delete_card_face_image(pack["id"], kind, tmp_path, url=url)
    delete_card_face_image(pack["id"], kind, tmp_path, url=url)
    assert not path.exists()
    delete_pack_media(pack["id"], tmp_path)
    delete_pack_media(pack["id"], tmp_path)
    assert not (tmp_path / pack["id"]).exists()


def test_resize_orientation_transparency_and_version(tmp_path):
    exif = Image.Exif()
    exif[274] = 6
    raw = image_bytes("JPEG", size=(1600, 1200), exif=exif)
    first = save_card_face_image("p", "A", raw, tmp_path)
    with Image.open(face_path(tmp_path, "p", first)) as image:
        assert image.size == (600, 800)
        assert image.getexif().get(274) is None
    second = save_card_face_image("p", "A", image_bytes("PNG", mode="RGBA"), tmp_path)
    assert first != second
    with Image.new("RGBA", (40, 40), (0, 0, 0, 0)) as source:
        buffer = BytesIO()
        source.save(buffer, format="PNG")
    transparent = save_card_face_image("p", "SJ", buffer.getvalue(), tmp_path)
    with Image.open(face_path(tmp_path, "p", transparent)) as image:
        assert image.mode == "RGBA" and image.getpixel((0, 0))[3] == 0


@pytest.mark.parametrize(
    "pack_id", ["../escape", "..", "", "a/b", "a\\b", "a.b", "x" * 65, "é", "a\n"]
)
def test_reject_path_traversal_all_operations(tmp_path, pack_id):
    for action in (
        lambda: save_card_face_image(pack_id, "A", image_bytes(), tmp_path),
        lambda: delete_card_face_image(pack_id, "A", tmp_path),
        lambda: delete_pack_media(pack_id, tmp_path),
    ):
        with pytest.raises(ValueError):
            action()


@pytest.mark.parametrize(
    "raw",
    [b"", b"not an image", b"x" * (MAX_UPLOAD_SIZE + 1)],
    ids=["empty", "corrupt", "oversized"],
)
def test_reject_corrupt_oversized(tmp_path, raw):
    with pytest.raises(ValueError):
        save_card_face_image("pack", "A", raw, tmp_path)
    assert not (tmp_path / "pack").exists()


def test_reject_invalid_kind_format_and_truncated_preserves_previous(tmp_path):
    raw = image_bytes()
    for kind in ("joker", "1", "../A", "a"):
        with pytest.raises(ValueError):
            save_card_face_image("pack", kind, raw, tmp_path)
        with pytest.raises(ValueError):
            delete_card_face_image("pack", kind, tmp_path)
    with pytest.raises(ValueError):
        save_card_face_image("pack", "A", image_bytes("BMP"), tmp_path)
    url = save_card_face_image("pack", "A", raw, tmp_path)
    path = face_path(tmp_path, "pack", url)
    before = path.read_bytes()
    with pytest.raises(ValueError):
        save_card_face_image("pack", "A", raw[:40], tmp_path)
    assert path.read_bytes() == before


def test_decompression_bomb_is_clean_validation_error(tmp_path, monkeypatch):
    raw = image_bytes(size=(80, 80))
    monkeypatch.setattr(Image, "MAX_IMAGE_PIXELS", 5000)
    with pytest.raises(ValueError, match="unsafe"):
        save_card_face_image("p", "A", raw, tmp_path)


def test_all_base_artwork_present_and_well_formed():
    directory = ROOT / "static" / "assets" / "base_deck"
    assert {p.stem for p in directory.glob("*.svg")} == {*CARD_KINDS, "back"}
    for path in directory.glob("*.svg"):
        svg = ElementTree.fromstring(path.read_text(encoding="utf-8"))
        assert svg.attrib["viewBox"] == "0 0 240 320"
        assert len(svg) > 5
