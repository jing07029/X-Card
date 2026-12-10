"""Thread-safe SQLite persistence with parameterized community queries."""

from contextlib import contextmanager
from datetime import datetime, timezone
import json
from pathlib import Path
import sqlite3
from threading import RLock
from typing import Iterator
from uuid import uuid4

from xcard.config import DB_PATH
from xcard.models.cards import CARD_KINDS
from xcard.models.rules import RuleDefinition


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds")


def _json(value: object) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


class NotFoundError(KeyError):
    """An explicit resource lookup miss, distinct from missing payload keys."""


class Database:
    def __init__(self, path: Path | str = DB_PATH, *, lazy: bool = False):
        self.path = path
        self._lock = RLock()
        self._connection: sqlite3.Connection | None = None
        self._closed = False
        if not lazy:
            self.open()

    def open(self) -> None:
        """Open once; applications may defer this until their startup context."""
        if self._closed:
            raise ValueError("Database is closed")
        if self._connection is not None:
            return
        path = self.path
        if str(path) != ":memory:":
            Path(path).parent.mkdir(parents=True, exist_ok=True)
        self._connection = sqlite3.connect(str(path), check_same_thread=False)
        self._connection.row_factory = sqlite3.Row
        self._closed = False
        with self._transaction() as connection:
            connection.execute("PRAGMA journal_mode=WAL")
            connection.executescript("""
                CREATE TABLE IF NOT EXISTS community_rules (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, author TEXT NOT NULL,
                    description TEXT NOT NULL, tags_json TEXT NOT NULL, rule_json TEXT NOT NULL,
                    dealing_mode TEXT NOT NULL, judging_mode TEXT NOT NULL,
                    min_players INTEGER NOT NULL, max_players INTEGER NOT NULL,
                    is_official INTEGER NOT NULL DEFAULT 0, likes INTEGER NOT NULL DEFAULT 0,
                    downloads INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL, updated_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS rules_modes ON community_rules(dealing_mode, judging_mode);
                CREATE TABLE IF NOT EXISTS card_face_packs (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, author TEXT NOT NULL,
                    faces_json TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
                );
            """)

    @contextmanager
    def _transaction(self, *, immediate: bool = False) -> Iterator[sqlite3.Connection]:
        with self._lock:
            if self._closed:
                raise ValueError("Database is closed")
            if self._connection is None:
                raise ValueError("Database has not started")
            with self._connection:
                if immediate:
                    self._connection.execute("BEGIN IMMEDIATE")
                yield self._connection

    def __enter__(self) -> "Database":
        return self

    def __exit__(self, *args: object) -> None:
        self.close()

    def close(self) -> None:
        with self._lock:
            if not self._closed:
                if self._connection is not None:
                    self._connection.close()
                self._closed = True

    @staticmethod
    def _rule_entry(row: sqlite3.Row) -> dict:
        data = dict(row)
        data["tags"] = json.loads(data.pop("tags_json"))
        data["rule_definition"] = json.loads(data.pop("rule_json"))
        data["is_official"] = bool(data["is_official"])
        return data

    def _write_rule(self, rule: RuleDefinition, rule_id: str, official: bool) -> None:
        normalized = rule.model_copy(update={"id": rule_id})
        now = _now()
        with self._transaction() as connection:
            connection.execute(
                """
                INSERT INTO community_rules
                (id,name,author,description,tags_json,rule_json,dealing_mode,judging_mode,
                 min_players,max_players,is_official,created_at,updated_at)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET
                    name=excluded.name, author=excluded.author, description=excluded.description,
                    tags_json=excluded.tags_json, rule_json=excluded.rule_json,
                    dealing_mode=excluded.dealing_mode, judging_mode=excluded.judging_mode,
                    min_players=excluded.min_players, max_players=excluded.max_players,
                    is_official=excluded.is_official, updated_at=excluded.updated_at
            """,
                (
                    rule_id,
                    rule.name,
                    rule.author,
                    rule.description,
                    _json(rule.tags),
                    normalized.model_dump_json(),
                    rule.dealing.mode,
                    rule.judging.mode,
                    rule.min_players,
                    rule.max_players,
                    int(official),
                    now,
                    now,
                ),
            )

    def seed_official_presets(self, presets_dir: Path) -> int:
        directory = Path(presets_dir)
        if (directory / "rules").is_dir():
            directory /= "rules"
        # Validate the entire batch before updating any rows.
        rules = [
            (path, RuleDefinition.model_validate_json(path.read_text(encoding="utf-8")))
            for path in sorted(directory.glob("*.json"))
        ]
        for path, rule in rules:
            self._write_rule(rule, rule.id or path.stem, True)
        return len(rules)

    def publish_rule(
        self,
        rule: RuleDefinition | dict,
        *,
        name: str | None = None,
        author: str | None = None,
        description: str | None = None,
        tags: list[str] | None = None,
    ) -> dict:
        data = rule.model_dump() if isinstance(rule, RuleDefinition) else dict(rule)
        for key, value in (
            ("name", name),
            ("author", author),
            ("description", description),
            ("tags", tags),
        ):
            if value is not None:
                data[key] = value
        validated = RuleDefinition.model_validate(data)
        rule_id = uuid4().hex
        self._write_rule(validated, rule_id, False)
        return self.get_rule(rule_id)

    def get_rule(self, rule_id: str) -> dict:
        with self._transaction() as connection:
            row = connection.execute(
                "SELECT * FROM community_rules WHERE id=?", (rule_id,)
            ).fetchone()
        if row is None:
            raise NotFoundError(rule_id)
        return self._rule_entry(row)

    def list_rules(
        self,
        *,
        q: str = "",
        dealing_mode: str | None = None,
        judging_mode: str | None = None,
        players: int | None = None,
        player_count: int | None = None,
        tag: str | None = None,
        sort: str = "newest",
        limit: int = 50,
        offset: int = 0,
        official_only: bool | None = None,
    ) -> dict:
        orders = {
            "newest": "created_at DESC, id ASC",
            "popular": "likes DESC, created_at DESC, id ASC",
            "downloads": "downloads DESC, created_at DESC, id ASC",
        }
        if (sort not in orders or type(limit) is not int or type(offset) is not int
                or not 1 <= limit <= 100 or offset < 0):
            raise ValueError("Invalid sort or pagination")
        if players is not None and player_count is not None and players != player_count:
            raise ValueError("Conflicting player counts")
        count = players if players is not None else player_count
        if count is not None and not 2 <= count <= 4:
            raise ValueError("Player count must be 2..4")
        if official_only is not None and type(official_only) is not bool:
            raise ValueError("official_only must be a boolean")
        clauses: list[str] = []
        values: list[object] = []
        if official_only:
            clauses.append("is_official=1")
        if q:
            # A literal substring search; '%' and '_' are not wildcard operators.
            clauses.append(
                "(instr(lower(name),lower(?))>0 OR instr(lower(description),lower(?))>0 OR instr(lower(author),lower(?))>0)"
            )
            values.extend([q, q, q])
        for column, value, allowed in (
            ("dealing_mode", dealing_mode, ("auto_deal", "manual_draw")),
            ("judging_mode", judging_mode, ("auto_judge", "manual_judge")),
        ):
            if value is not None:
                if value not in allowed:
                    raise ValueError(f"Invalid {column}")
                clauses.append(f"{column}=?")
                values.append(value)
        if count is not None:
            clauses.append("min_players<=? AND max_players>=?")
            values.extend([count, count])
        if tag is not None:
            clauses.append("EXISTS (SELECT 1 FROM json_each(tags_json) WHERE value=?)")
            values.append(tag)
        where = " WHERE " + " AND ".join(clauses) if clauses else ""
        with self._transaction() as connection:
            total = connection.execute(
                "SELECT count(*) FROM community_rules" + where, values
            ).fetchone()[0]
            rows = connection.execute(
                "SELECT * FROM community_rules"
                + where
                + f" ORDER BY {orders[sort]} LIMIT ? OFFSET ?",
                [*values, limit, offset],
            ).fetchall()
        return {"items": [self._rule_entry(row) for row in rows], "total": total,
                "limit": limit, "offset": offset}

    def update_rule(self, rule_id: str, rule: RuleDefinition | dict) -> dict:
        with self._lock:
            if self.get_rule(rule_id)["is_official"]:
                raise ValueError("Official presets are managed by seeding")
            self._write_rule(RuleDefinition.model_validate(rule), rule_id, False)
            return self.get_rule(rule_id)

    def delete_rule(self, rule_id: str) -> None:
        with self._transaction() as connection:
            if self.get_rule(rule_id)["is_official"]:
                raise ValueError("Cannot delete an official preset")
            connection.execute("DELETE FROM community_rules WHERE id=?", (rule_id,))

    def like_rule(self, rule_id: str) -> dict:
        with self._transaction() as connection:
            if not connection.execute(
                "UPDATE community_rules SET likes=likes+1 WHERE id=?", (rule_id,)
            ).rowcount:
                raise NotFoundError(rule_id)
            likes = connection.execute(
                "SELECT likes FROM community_rules WHERE id=?", (rule_id,)
            ).fetchone()[0]
        return {"id": rule_id, "likes": likes}

    def download_rule(self, rule_id: str) -> dict:
        with self._transaction() as connection:
            if not connection.execute(
                "UPDATE community_rules SET downloads=downloads+1 WHERE id=?",
                (rule_id,),
            ).rowcount:
                raise NotFoundError(rule_id)
            row = connection.execute(
                "SELECT rule_json FROM community_rules WHERE id=?", (rule_id,)
            ).fetchone()
        return json.loads(row[0])

    @staticmethod
    def _base_pack() -> dict:
        return {
            "id": "base",
            "name": "经典皇家牌面",
            "author": "Official",
            "is_builtin": True,
            "faces": {
                kind: f"/static/assets/base_deck/{kind}.svg" for kind in CARD_KINDS
            },
            "created_at": None,
            "updated_at": None,
        }

    @staticmethod
    def _pack_entry(row: sqlite3.Row) -> dict:
        data = dict(row)
        data["faces"] = json.loads(data.pop("faces_json"))
        data["is_builtin"] = False
        return data

    def create_card_face_pack(self, name: str, author: str = "Anonymous") -> dict:
        if not name.strip():
            raise ValueError("Pack name must not be empty")
        pack_id, now = uuid4().hex, _now()
        with self._transaction() as connection:
            connection.execute(
                "INSERT INTO card_face_packs VALUES (?,?,?,?,?,?)",
                (pack_id, name, author, "{}", now, now),
            )
        return self.get_card_face_pack(pack_id)

    def get_card_face_pack(self, pack_id: str) -> dict:
        if pack_id == "base":
            return self._base_pack()
        with self._transaction() as connection:
            return self._read_card_face_pack(connection, pack_id)

    def _read_card_face_pack(
        self, connection: sqlite3.Connection, pack_id: str
    ) -> dict:
        row = connection.execute(
            "SELECT * FROM card_face_packs WHERE id=?", (pack_id,)
        ).fetchone()
        if row is None:
            raise NotFoundError(pack_id)
        return self._pack_entry(row)

    def list_card_face_packs(self) -> list[dict]:
        with self._transaction() as connection:
            rows = connection.execute(
                "SELECT * FROM card_face_packs ORDER BY created_at DESC, id ASC"
            ).fetchall()
        return [self._base_pack(), *[self._pack_entry(row) for row in rows]]

    def update_card_face_pack(
        self,
        pack_id: str,
        *,
        name: str | None = None,
        author: str | None = None,
        faces: dict[str, str] | None = None,
    ) -> dict:
        if pack_id == "base":
            raise ValueError("The built-in pack is immutable")
        if name is not None and not name.strip():
            raise ValueError("Pack name must not be empty")
        if faces is not None and any(
            k not in CARD_KINDS or not isinstance(v, str) for k, v in faces.items()
        ):
            raise ValueError("Invalid face mapping")
        with self._transaction(immediate=True) as connection:
            pack = self._read_card_face_pack(connection, pack_id)
            connection.execute(
                "UPDATE card_face_packs SET name=?, author=?, faces_json=?, updated_at=? WHERE id=?",
                (
                    name if name is not None else pack["name"],
                    author if author is not None else pack["author"],
                    _json(faces if faces is not None else pack["faces"]),
                    _now(),
                    pack_id,
                ),
            )
            return self._read_card_face_pack(connection, pack_id)

    def set_card_face(
        self, pack_id: str, card_kind: str, url: str, *, return_previous: bool = False
    ) -> dict | tuple[dict, str | None]:
        """Set a face, optionally returning the URL replaced by this transaction."""
        if not isinstance(url, str):
            raise ValueError("Invalid face URL")
        return self._change_card_face(pack_id, card_kind, url, return_previous)

    def delete_card_face(
        self, pack_id: str, card_kind: str, *, return_previous: bool = False
    ) -> dict | tuple[dict, str | None]:
        return self._change_card_face(pack_id, card_kind, None, return_previous)

    def _change_card_face(
        self, pack_id: str, card_kind: str, url: str | None, return_previous: bool
    ) -> dict | tuple[dict, str | None]:
        if pack_id == "base":
            raise ValueError("The built-in pack is immutable")
        if card_kind not in CARD_KINDS:
            raise ValueError("Unknown card kind")
        with self._transaction(immediate=True) as connection:
            pack = self._read_card_face_pack(connection, pack_id)
            previous = pack["faces"].get(card_kind)
            if url is None:
                pack["faces"].pop(card_kind, None)
            else:
                pack["faces"][card_kind] = url
            connection.execute(
                "UPDATE card_face_packs SET faces_json=?, updated_at=? WHERE id=?",
                (_json(pack["faces"]), _now(), pack_id),
            )
            result = self._read_card_face_pack(connection, pack_id)
            return (result, previous) if return_previous else result

    def delete_card_face_pack(self, pack_id: str) -> None:
        if pack_id == "base":
            raise ValueError("Cannot delete the built-in pack")
        with self._transaction() as connection:
            if not connection.execute(
                "DELETE FROM card_face_packs WHERE id=?", (pack_id,)
            ).rowcount:
                raise NotFoundError(pack_id)
