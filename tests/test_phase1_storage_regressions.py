"""Regression coverage for Phase 1 findings 8 and 9."""

from concurrent.futures import ThreadPoolExecutor
import re
import sqlite3
from threading import Event
from types import SimpleNamespace

import pytest

from test_storage_and_media import face_path, image_bytes
from xcard.storage.database import Database
from xcard.storage import media
from xcard.storage.media import (
    delete_card_face_image,
    remove_pack_card_face,
    save_card_face_image,
    save_pack_card_face,
)


@pytest.mark.parametrize("operation", ["set", "delete", "update"])
def test_pack_modifications_serialize_across_database_connections(
    tmp_path, monkeypatch, operation
):
    path = tmp_path / "shared.db"
    with Database(path) as first, Database(path) as second:
        pack_id = first.create_card_face_pack("Original", "Artist")["id"]
        first.update_card_face_pack(pack_id, faces={"A": "old", "K": "keep"})
        read_completed, release, second_begin = Event(), Event(), Event()
        read_pack = first._read_card_face_pack

        def pause_after_read(connection, requested_id):
            pack = read_pack(connection, requested_id)
            if not read_completed.is_set():
                assert connection.in_transaction
                read_completed.set()
                assert release.wait(5), "Writer was never released"
            return pack

        monkeypatch.setattr(first, "_read_card_face_pack", pause_after_read)
        statements = []

        def trace(sql):
            statements.append(sql)
            if sql == "BEGIN IMMEDIATE":
                second_begin.set()

        second._connection.set_trace_callback(trace)
        actions = {
            "set": lambda: first.set_card_face(pack_id, "A", "new"),
            "delete": lambda: first.delete_card_face(pack_id, "A"),
            "update": lambda: first.update_card_face_pack(pack_id, name="Renamed"),
        }
        with ThreadPoolExecutor(max_workers=2) as pool:
            writer = pool.submit(actions[operation])
            try:
                assert read_completed.wait(5)
                follower = pool.submit(second.set_card_face, pack_id, "Q", "added")
                assert second_begin.wait(5), (
                    "Second writer never requested its write lock"
                )
            finally:
                release.set()
            writer.result(timeout=5)
            follower.result(timeout=5)
        final = second.get_card_face_pack(pack_id)
        expected = {"K": "keep", "Q": "added"}
        if operation != "delete":
            expected["A"] = "new" if operation == "set" else "old"
        assert final["faces"] == expected
        assert final["name"] == ("Renamed" if operation == "update" else "Original")
        assert final["author"] == "Artist"
        assert statements.index("BEGIN IMMEDIATE") < next(
            i for i, sql in enumerate(statements) if sql.startswith("SELECT")
        )


@pytest.mark.parametrize("operation", ["set", "delete", "update"])
def test_pack_failed_transaction_rolls_back_and_releases_lock(tmp_path, operation):
    path = tmp_path / "rollback.db"
    with Database(path) as first, Database(path) as second:
        pack_id = first.create_card_face_pack("Test")["id"]
        first.set_card_face(pack_id, "A", "old")
        first._connection.execute(
            "CREATE TRIGGER fail_face BEFORE UPDATE ON card_face_packs "
            "BEGIN SELECT RAISE(ABORT, 'injected failure'); END"
        )
        action = {
            "set": lambda: first.set_card_face(pack_id, "K", "new"),
            "delete": lambda: first.delete_card_face(pack_id, "A"),
            "update": lambda: first.update_card_face_pack(pack_id, name="Changed"),
        }[operation]
        with pytest.raises(sqlite3.IntegrityError, match="injected failure"):
            action()
        first._connection.execute("DROP TRIGGER fail_face")
        second.set_card_face(pack_id, "Q", "added")
        assert first.get_card_face_pack(pack_id)["faces"] == {"A": "old", "Q": "added"}
        assert first.get_card_face_pack(pack_id)["name"] == "Test"


def test_unique_versions_do_not_overwrite_and_delete_only_requested_version(tmp_path):
    first = save_card_face_image("pack", "A", image_bytes(), tmp_path)
    original = face_path(tmp_path, "pack", first).read_bytes()
    second = save_card_face_image("pack", "A", image_bytes(size=(40, 50)), tmp_path)
    assert re.fullmatch(r"/uploads/card_faces/pack/A_[0-9a-f]{12}\.webp", first)
    assert first != second
    assert face_path(tmp_path, "pack", first).read_bytes() == original
    assert face_path(tmp_path, "pack", second).exists()
    delete_card_face_image("pack", "A", tmp_path, url=second)
    assert not face_path(tmp_path, "pack", second).exists()
    assert face_path(tmp_path, "pack", first).read_bytes() == original


def test_version_collision_never_overwrites_existing_face(tmp_path, monkeypatch):
    url = save_card_face_image("pack", "A", image_bytes(), tmp_path)
    path = face_path(tmp_path, "pack", url)
    original = path.read_bytes()
    version = path.stem.split("_")[1]
    monkeypatch.setattr(media, "uuid4", lambda: SimpleNamespace(hex=version + "0" * 20))
    with pytest.raises(FileExistsError):
        save_card_face_image("pack", "A", image_bytes(size=(10, 10)), tmp_path)
    assert path.read_bytes() == original
    assert list(path.parent.iterdir()) == [path]


def test_media_coordinator_replaces_then_removes_committed_version(tmp_path):
    with Database(tmp_path / "db.sqlite") as db:
        pack_id = db.create_card_face_pack("Test")["id"]
        first = save_pack_card_face(db, pack_id, "A", image_bytes(), tmp_path)["faces"][
            "A"
        ]
        second = save_pack_card_face(
            db, pack_id, "A", image_bytes(size=(40, 50)), tmp_path
        )["faces"]["A"]
        assert db.get_card_face_pack(pack_id)["faces"]["A"] == second
        assert first != second
        assert not face_path(tmp_path, pack_id, first).exists()
        assert face_path(tmp_path, pack_id, second).exists()
        assert not remove_pack_card_face(db, pack_id, "A", tmp_path)["faces"]
        assert not face_path(tmp_path, pack_id, second).exists()
        assert not remove_pack_card_face(db, pack_id, "A", tmp_path)["faces"]


@pytest.mark.parametrize("operation", ["save", "remove"])
@pytest.mark.parametrize("failure", ["update", "commit"])
def test_media_coordinator_keeps_previous_face_on_database_failure(
    tmp_path, operation, failure
):
    with Database(tmp_path / "db.sqlite") as db:
        pack_id = db.create_card_face_pack("Test")["id"]
        old = save_pack_card_face(db, pack_id, "A", image_bytes(), tmp_path)["faces"][
            "A"
        ]
        original = face_path(tmp_path, pack_id, old).read_bytes()
        if failure == "update":
            db._connection.execute(
                "CREATE TRIGGER fail_face BEFORE UPDATE ON card_face_packs "
                "BEGIN SELECT RAISE(ABORT, 'injected failure'); END"
            )
        else:
            # The UPDATE succeeds, but its transaction fails at COMMIT.
            db._connection.execute("PRAGMA foreign_keys=ON")
            db._connection.executescript(
                "CREATE TABLE parent(id INTEGER PRIMARY KEY);"
                "CREATE TABLE child(parent_id INTEGER REFERENCES parent(id) "
                "DEFERRABLE INITIALLY DEFERRED);"
                "CREATE TRIGGER fail_face AFTER UPDATE ON card_face_packs "
                "BEGIN INSERT INTO child VALUES (99); END;"
            )
        with pytest.raises(sqlite3.IntegrityError):
            if operation == "save":
                save_pack_card_face(
                    db, pack_id, "A", image_bytes(size=(20, 30)), tmp_path
                )
            else:
                remove_pack_card_face(db, pack_id, "A", tmp_path)
        assert db.get_card_face_pack(pack_id)["faces"] == {"A": old}
        assert face_path(tmp_path, pack_id, old).read_bytes() == original
        assert list((tmp_path / pack_id).iterdir()) == [
            face_path(tmp_path, pack_id, old)
        ]


@pytest.mark.parametrize("pack_id", ["missing", "base"])
def test_failed_pack_save_does_not_leave_new_media(tmp_path, pack_id):
    with Database(tmp_path / "db.sqlite") as db:
        with pytest.raises((ValueError, KeyError)):
            save_pack_card_face(db, pack_id, "A", image_bytes(), tmp_path)
        assert not list((tmp_path / pack_id).glob("*"))


@pytest.mark.parametrize(
    "old_url",
    [
        "/uploads/card_faces/other/A.webp",
        "/uploads/card_faces/pack/K.webp",
        "/uploads/card_faces/pack/../A.webp",
        "/uploads/card_faces/pack/%2e%2e/A.webp",
        "/uploads/card_faces/pack/..\\A.webp",
        "https://example.com/uploads/card_faces/pack/A.webp",
        "//example.com/uploads/card_faces/pack/A.webp",
        "/static/assets/base_deck/A.svg",
    ],
)
def test_media_cleanup_never_deletes_unmanaged_or_escaping_urls(tmp_path, old_url):
    protected = tmp_path / "A.webp"
    protected.write_bytes(b"protected")
    (tmp_path / "other").mkdir()
    other = tmp_path / "other" / "A.webp"
    other.write_bytes(b"other pack")
    with Database(tmp_path / "db.sqlite") as db:
        # Use a fixed safe pack ID so malformed stored URLs target the same pack.
        with db._transaction() as connection:
            connection.execute(
                "INSERT INTO card_face_packs VALUES ('pack','Test','Artist','{}','now','now')"
            )
        kind_path = tmp_path / "pack"
        kind_path.mkdir()
        other_kind = kind_path / "K.webp"
        other_kind.write_bytes(b"other kind")
        db.set_card_face("pack", "A", old_url)
        with pytest.raises(ValueError):
            delete_card_face_image("pack", "A", tmp_path, url=old_url)
        fresh = save_pack_card_face(db, "pack", "A", image_bytes(), tmp_path)["faces"][
            "A"
        ]
        assert face_path(tmp_path, "pack", fresh).exists()
        db.set_card_face("pack", "A", old_url)
        remove_pack_card_face(db, "pack", "A", tmp_path)
        assert protected.read_bytes() == b"protected"
        assert other.read_bytes() == b"other pack"
        assert other_kind.read_bytes() == b"other kind"


def test_media_coordinator_cleans_legacy_url_with_cache_query(tmp_path):
    with Database(tmp_path / "db.sqlite") as db:
        pack_id = db.create_card_face_pack("Test")["id"]
        directory = tmp_path / pack_id
        directory.mkdir()
        legacy = directory / "A.webp"
        legacy.write_bytes(b"old")
        db.set_card_face(pack_id, "A", f"/uploads/card_faces/{pack_id}/A.webp?v=123")
        save_pack_card_face(db, pack_id, "A", image_bytes(), tmp_path)
        assert not legacy.exists()
