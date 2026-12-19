"""Versioned REST endpoints, bounded uploads, and the WebSocket protocol."""

import json
import asyncio
from pathlib import Path
import re
import socket as socket  # Preserve the api.socket hook used by network discovery tests.
import warnings

from aiohttp import BodyPartReader, MultipartReader, WSMsgType, web
from aiohttp.http_exceptions import HttpProcessingError
from aiohttp.multipart import BadContentDispositionHeader, BadContentDispositionParam

from xcard.config import MAX_UPLOAD_SIZE
from xcard.models.cards import CARD_KIND_META, CARD_KINDS
from xcard.models.rules import RuleDefinition
from xcard.server.rooms import RoomError, RoomManager
from xcard.server.network import network_info
from xcard.server.tunnel import TunnelManager
from xcard.storage.database import BUILTIN_PACK_IDS, Database, PRESET_AVATARS
from xcard.storage.media import (delete_pack_media, remove_pack_card_face, save_pack_card_face,
                                 save_profile_avatar, remove_profile_avatar, _delete_previous_avatar)

DB = web.AppKey("db", Database)
ROOMS = web.AppKey("rooms", RoomManager)
UPLOADS = web.AppKey("uploads_dir", Path)
STATIC = web.AppKey("static_dir", Path)
HOST = web.AppKey("host", str)
PORT = web.AppKey("port", int)
AVATARS = web.AppKey("avatars_dir", Path)
PUBLIC_URL = web.AppKey("public_url", str)
TUNNEL = web.AppKey("tunnel", TunnelManager)
TRUSTED_PROXIES = web.AppKey("trusted_proxies", set)
PACK_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")
FILENAME = re.compile(r"[A-Za-z0-9_-]+\.webp")


def server_urls(port: int, host: str = "0.0.0.0") -> list[str]:
    """Compatibility wrapper for categorized, VPN-aware discovery."""
    return network_info(port, host)["urls"]


class BoundedMultipartStream:
    """Bound raw bytes and header/preamble lines, including chunked input.

    Parser pushback stays local: lookahead is counted once, without using the
    deprecated StreamReader.unread_data API.
    """

    LINE_LIMIT = 8 * 1024
    HEADER_LIMIT = 64 * 1024

    def __init__(self, source, limit: int):
        self.source, self.limit = source, limit
        self.total = self.line_bytes = 0
        self.buffer = bytearray()

    async def _fill(self, size: int) -> None:
        chunk = await self.source.read(min(size, 64 * 1024, self.limit - self.total + 1))
        self.total += len(chunk)
        if self.total > self.limit:
            raise web.HTTPRequestEntityTooLarge(max_size=self.limit, actual_size=self.total)
        self.buffer.extend(chunk)

    async def read(self, size: int) -> bytes:
        if not self.buffer:
            await self._fill(size)
        result = bytes(self.buffer[:size])
        del self.buffer[:size]
        return result

    async def readline(self) -> bytes:
        while b"\n" not in self.buffer and not self.source.at_eof():
            if len(self.buffer) >= self.LINE_LIMIT:
                self._line_overflow()
            await self._fill(self.LINE_LIMIT + 1 - len(self.buffer))
        end = self.buffer.find(b"\n") + 1 or len(self.buffer)
        self.line_bytes += end
        if end > self.LINE_LIMIT or self.line_bytes > self.HEADER_LIMIT:
            self._line_overflow()
        result = bytes(self.buffer[:end])
        del self.buffer[:end]
        return result

    def _line_overflow(self) -> None:
        raise web.HTTPRequestEntityTooLarge(max_size=self.HEADER_LIMIT,
                                            actual_size=self.line_bytes + len(self.buffer))

    def unread_data(self, data: bytes) -> None:
        self.buffer[:0] = data

    def at_eof(self) -> bool:
        return not self.buffer and self.source.at_eof()


async def object_body(request: web.Request, allowed: set[str] | None = None) -> dict:
    try:
        data = await request.json()
    except (LookupError, UnicodeDecodeError, RecursionError, ValueError) as exc:
        raise RoomError("Malformed JSON body", "invalid_json", 400) from exc
    if not isinstance(data, dict):
        raise ValueError("JSON body must be an object")
    if allowed is not None and data.keys() - allowed:
        raise ValueError("Unexpected fields: " + ", ".join(sorted(data.keys() - allowed)))
    return data


def text_field(data: dict, key: str, default: str | None = None) -> str:
    value = data.get(key, default)
    if not isinstance(value, str):
        raise ValueError(f"{key} must be a string")
    return value


async def health(request: web.Request) -> web.Response:
    return web.json_response({"status": "ok", "version": "0.1.0"})


async def server_info(request: web.Request) -> web.Response:
    tunnel = request.app.get(TUNNEL)
    options = dict(public_url=request.app.get(PUBLIC_URL),
                   tunnel=tunnel.snapshot() if tunnel else None,
                   headers=getattr(request, "headers", {}),
                   remote=getattr(request, "remote", None),
                   trusted_proxies=request.app.get(TRUSTED_PROXIES))
    if isinstance(request, web.Request):
        data = await asyncio.to_thread(network_info, request.app[PORT], request.app[HOST], **options)
    else:
        data = network_info(request.app[PORT], request.app[HOST], **options)
    return web.json_response(data)


async def card_kinds(request: web.Request) -> web.Response:
    return web.json_response({"kinds": [
        {**CARD_KIND_META[k], "label": CARD_KIND_META[k]["label_en"],
         "zh_label": CARD_KIND_META[k]["label_zh"],
         "base_url": f"/assets/base_deck/{k}.svg"} for k in CARD_KINDS
    ], "back_url": "/assets/base_deck/back.svg"})


async def list_packs(request: web.Request) -> web.Response:
    return web.json_response({"items": request.app[DB].list_card_face_packs()})


async def create_pack(request: web.Request) -> web.Response:
    data = await object_body(request, {"name", "author"})
    pack = request.app[DB].create_card_face_pack(
        text_field(data, "name"), text_field(data, "author", "Anonymous"))
    return web.json_response(pack, status=201)


async def get_pack(request: web.Request) -> web.Response:
    return web.json_response(request.app[DB].get_card_face_pack(request.match_info["pack_id"]))


async def read_upload(request: web.Request) -> bytes:
    """Read exactly one file using the shared raw-stream and decoded-file bounds."""
    if request.content_type != "multipart/form-data":
        raise ValueError("Expected a multipart file upload")
    if request.content_length is not None and request.content_length > request.client_max_size:
        raise web.HTTPRequestEntityTooLarge(max_size=request.client_max_size,
                                            actual_size=request.content_length)
    stream = BoundedMultipartStream(request.content, request.client_max_size)
    try:
        with warnings.catch_warnings():
            # Invalid disposition metadata is a client error, not a process
            # warning (or a 500 when warnings are treated as errors).
            warnings.simplefilter("error", BadContentDispositionHeader)
            warnings.simplefilter("error", BadContentDispositionParam)
            reader = MultipartReader(request.headers, stream)
            field = await reader.next()
            if not isinstance(field, BodyPartReader) or field.name != "file" or not field.filename:
                raise ValueError("Expected multipart file field named file")
            raw = bytearray()
            while chunk := await field.read_chunk(size=64 * 1024):
                if len(raw) + len(chunk) > MAX_UPLOAD_SIZE:
                    raise web.HTTPRequestEntityTooLarge(max_size=MAX_UPLOAD_SIZE,
                                                        actual_size=len(raw) + len(chunk))
                raw.extend(chunk)
            if await reader.next() is not None:
                raise ValueError("Only one file field is allowed")
            # Include epilogue bytes before committing media.
            while await stream.read(64 * 1024):
                pass
    except (HttpProcessingError, LookupError, UnicodeDecodeError, ValueError,
            AssertionError, ConnectionError, BadContentDispositionHeader,
            BadContentDispositionParam) as exc:
        raise ValueError("Malformed multipart upload") from exc
    return bytes(raw)


async def upload_face(request: web.Request) -> web.Response:
    pack_id, kind = request.match_info["pack_id"], request.match_info["card_kind"]
    if not PACK_ID.fullmatch(pack_id) or kind not in CARD_KINDS or pack_id in BUILTIN_PACK_IDS:
        raise ValueError("Invalid pack or card kind")
    request.app[DB].get_card_face_pack(pack_id)
    raw = await read_upload(request)
    pack = await asyncio.to_thread(save_pack_card_face, request.app[DB], pack_id, kind,
                                   raw, request.app[UPLOADS])
    await request.app[ROOMS].refresh_pack_for_rooms(pack_id)
    return web.json_response(pack)


async def delete_face(request: web.Request) -> web.Response:
    pack_id, kind = request.match_info["pack_id"], request.match_info["card_kind"]
    pack = remove_pack_card_face(request.app[DB], pack_id, kind, request.app[UPLOADS])
    await request.app[ROOMS].refresh_pack_for_rooms(pack_id)
    return web.json_response(pack)


async def delete_pack(request: web.Request) -> web.Response:
    pack_id = request.match_info["pack_id"]
    if not PACK_ID.fullmatch(pack_id) or pack_id in BUILTIN_PACK_IDS:
        raise ValueError("Cannot delete this pack")
    request.app[DB].delete_card_face_pack(pack_id)
    delete_pack_media(pack_id, request.app[UPLOADS])
    await request.app[ROOMS].refresh_pack_for_rooms(pack_id)
    return web.json_response({"deleted": pack_id})


async def validate_rule(request: web.Request) -> web.Response:
    rule = RuleDefinition.model_validate(await object_body(request))
    return web.json_response({"valid": True, "normalized": rule.model_dump()})


async def list_rules(request: web.Request) -> web.Response:
    query = request.query
    official_only = None
    if "official_only" in query:
        value = query["official_only"].lower()
        if value not in ("true", "false"):
            raise ValueError("official_only must be true or false")
        official_only = value == "true"
    data = request.app[DB].list_rules(
        q=query.get("q", ""), dealing_mode=query.get("dealing_mode"),
        judging_mode=query.get("judging_mode"),
        players=int(query["players"]) if "players" in query else None,
        tag=query.get("tag"), sort=query.get("sort", "newest"),
        limit=int(query.get("limit", "50")), offset=int(query.get("offset", "0")),
        official_only=official_only)
    return web.json_response(data)


async def get_rule(request: web.Request) -> web.Response:
    return web.json_response(request.app[DB].get_rule(request.match_info["rule_id"]))


async def publish_rule(request: web.Request) -> web.Response:
    data = await object_body(request, {"rule_definition", "name", "author", "description", "tags", "author_profile_id"})
    if "rule_definition" not in data:
        raise ValueError("rule_definition is required")
    rule = RuleDefinition.model_validate(data["rule_definition"])
    if data.get("author_profile_id") is not None:
        authenticate_profile(request, data["author_profile_id"])
    metadata = {k: v for k, v in data.items() if k != "rule_definition"}
    return web.json_response(request.app[DB].publish_rule(rule, **metadata), status=201)


async def like_rule(request: web.Request) -> web.Response:
    return web.json_response(request.app[DB].like_rule(request.match_info["rule_id"]))


async def download_rule(request: web.Request) -> web.Response:
    db, rule_id = request.app[DB], request.match_info["rule_id"]
    return web.json_response(db.download_rule(rule_id))


async def list_rooms(request: web.Request) -> web.Response:
    return web.json_response({"items": request.app[ROOMS].list_rooms()})


async def create_room(request: web.Request) -> web.Response:
    data = await object_body(request, {"nickname", "rule_id", "rule_definition", "room_code", "card_face_pack_id", "profile_id", "profile_token"})
    if "nickname" not in data:
        raise ValueError("nickname is required")
    if "X-Profile-Token" in request.headers:
        data["profile_token"] = request.headers["X-Profile-Token"]
    return web.json_response(await request.app[ROOMS].create_room(**data), status=201)


async def join_room(request: web.Request) -> web.Response:
    data = await object_body(request, {"nickname", "player_id", "player_token", "card_face_pack_id", "profile_id", "profile_token"})
    if "nickname" not in data:
        raise ValueError("nickname is required")
    if "X-Profile-Token" in request.headers:
        data["profile_token"] = request.headers["X-Profile-Token"]
    return web.json_response(await request.app[ROOMS].join_room(request.match_info["room_code"], **data))


async def leave_room(request: web.Request) -> web.Response:
    fields = {"player_id", "player_token"}
    data = await object_body(request, fields)
    if not all(isinstance(data.get(key), str) and data[key] for key in fields):
        raise ValueError("player_id and player_token are required")
    await request.app[ROOMS].leave_room(request.match_info["room_code"], **data)
    return web.json_response({"left": True})


async def get_room(request: web.Request) -> web.Response:
    return web.json_response(request.app[ROOMS].get_room_public(request.match_info["room_code"]))


async def websocket(request: web.Request) -> web.WebSocketResponse:
    manager, code = request.app[ROOMS], request.match_info["room_code"]
    pid = request.query.get("player_id", "")
    manager.authenticate_ws(code, pid, request.query.get("token", ""))
    ws = web.WebSocketResponse(heartbeat=25.0)
    await ws.prepare(request)
    try:
        await manager.attach_ws(code, pid, ws)
        async for message in ws:
            if manager._room(code).sockets.get(pid) is not ws:
                break
            if message.type == WSMsgType.TEXT:
                try:
                    payload = json.loads(message.data)
                except (RecursionError, ValueError, UnicodeDecodeError):
                    await manager.send_error(code, pid, ws, "invalid_json", "Malformed JSON message")
                    continue
                await manager.handle_ws_message(code, pid, payload, source_ws=ws)
            elif message.type == WSMsgType.BINARY:
                await manager.handle_ws_message(code, pid, None, source_ws=ws)
            elif message.type == WSMsgType.ERROR:
                break
    finally:
        await manager.detach_ws(code, pid, ws)
        await manager._close(ws)
    return ws


async def uploaded_file(request: web.Request) -> web.FileResponse:
    pack_id, filename = request.match_info["pack_id"], request.match_info["filename"]
    if not PACK_ID.fullmatch(pack_id) or not FILENAME.fullmatch(filename):
        raise web.HTTPNotFound()
    root = request.app[UPLOADS].resolve()
    directory = root / pack_id
    path = directory / filename
    if (directory.is_symlink() or path.is_symlink() or
            path.resolve().parent.parent != root or not path.is_file()):
        raise web.HTTPNotFound()
    return web.FileResponse(path, headers={"Cache-Control": "public, max-age=31536000, immutable"})


PROFILE_FIELDS = {"nickname", "bio", "title", "avatar_url", "favorite_pack_id"}


def authenticate_profile(request: web.Request, profile_id: str, token: str | None = None) -> None:
    request.app[DB].get_profile(profile_id)
    token = request.headers.get("X-Profile-Token", token)
    if not token:
        raise RoomError("Profile token required", "unauthorized", 401)
    if not request.app[DB].verify_profile_token(profile_id, token):
        raise RoomError("Invalid profile token", "forbidden", 403)


def validate_public_avatar(data: dict) -> None:
    url = data.get("avatar_url")
    if url is not None and (not isinstance(url, str) or url not in PRESET_AVATARS):
        raise ValueError("avatar_url must be null or a supported preset; upload custom avatars separately")


async def create_profile(request: web.Request) -> web.Response:
    data = await object_body(request, PROFILE_FIELDS)
    if "nickname" not in data:
        raise ValueError("nickname is required")
    validate_public_avatar(data)
    profile, token = request.app[DB].create_profile(**data)
    return web.json_response({"profile": profile, "profile_token": token}, status=201)


async def get_profile(request: web.Request) -> web.Response:
    return web.json_response({"profile": request.app[DB].get_profile(request.match_info["profile_id"])})


async def update_profile(request: web.Request) -> web.Response:
    data = await object_body(request, PROFILE_FIELDS | {"profile_token"})
    profile_id = request.match_info["profile_id"]
    authenticate_profile(request, profile_id, data.pop("profile_token", None))
    validate_public_avatar(data)
    previous = request.app[DB].get_profile(profile_id)["avatar_url"]
    profile = request.app[DB].update_profile(profile_id, **data)
    if "avatar_url" in data:
        _delete_previous_avatar(profile_id, previous, request.app[AVATARS])
    await request.app[ROOMS].refresh_profile_for_rooms(profile_id)
    return web.json_response({"profile": profile})


async def upload_avatar(request: web.Request) -> web.Response:
    profile_id = request.match_info["profile_id"]
    authenticate_profile(request, profile_id)
    raw = await read_upload(request)
    profile = await asyncio.to_thread(save_profile_avatar, request.app[DB], profile_id,
                                      raw, request.app[AVATARS])
    await request.app[ROOMS].refresh_profile_for_rooms(profile_id)
    return web.json_response({"profile": profile})


async def delete_avatar(request: web.Request) -> web.Response:
    profile_id = request.match_info["profile_id"]
    authenticate_profile(request, profile_id)
    profile = remove_profile_avatar(request.app[DB], profile_id, request.app[AVATARS])
    await request.app[ROOMS].refresh_profile_for_rooms(profile_id)
    return web.json_response({"profile": profile})


async def avatar_file(request: web.Request) -> web.FileResponse:
    filename = request.match_info["filename"]
    if not FILENAME.fullmatch(filename):
        raise web.HTTPNotFound()
    root = request.app[AVATARS].resolve()
    path = root / filename
    if path.is_symlink() or path.resolve().parent != root or not path.is_file():
        raise web.HTTPNotFound()
    return web.FileResponse(path, headers={"Cache-Control": "public, max-age=31536000, immutable"})


def register_routes(app: web.Application) -> None:
    app.add_routes([
        web.get("/api/v1/health", health), web.get("/api/v1/server-info", server_info),
        web.post("/api/v1/profiles", create_profile),
        web.get("/api/v1/profiles/{profile_id}", get_profile),
        web.put("/api/v1/profiles/{profile_id}", update_profile),
        web.post("/api/v1/profiles/{profile_id}/avatar", upload_avatar),
        web.delete("/api/v1/profiles/{profile_id}/avatar", delete_avatar),
        web.get("/uploads/avatars/{filename}", avatar_file),
        web.get("/api/v1/cards/kinds", card_kinds),
        web.get("/api/v1/card-faces", list_packs), web.post("/api/v1/card-faces", create_pack),
        web.get("/api/v1/card-faces/{pack_id}", get_pack),
        web.delete("/api/v1/card-faces/{pack_id}", delete_pack),
        web.post("/api/v1/card-faces/{pack_id}/faces/{card_kind}", upload_face),
        web.delete("/api/v1/card-faces/{pack_id}/faces/{card_kind}", delete_face),
        web.post("/api/v1/rules/validate", validate_rule),
        web.get("/api/v1/community/rules", list_rules),
        web.post("/api/v1/community/rules", publish_rule),
        web.get("/api/v1/community/rules/{rule_id}", get_rule),
        web.post("/api/v1/community/rules/{rule_id}/like", like_rule),
        web.post("/api/v1/community/rules/{rule_id}/download", download_rule),
        web.get("/api/v1/rooms", list_rooms), web.post("/api/v1/rooms", create_room),
        web.post("/api/v1/rooms/{room_code}/join", join_room),
        web.post("/api/v1/rooms/{room_code}/leave", leave_room),
        web.get("/api/v1/rooms/{room_code}", get_room),
        web.get("/ws/rooms/{room_code}", websocket),
        web.get("/uploads/card_faces/{pack_id}/{filename}", uploaded_file),
    ])
