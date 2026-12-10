"""Regression coverage for all thirteen Milestone A backend review findings."""

import asyncio
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
from pathlib import Path
import sqlite3
import struct
import sys
import threading
from types import SimpleNamespace
import zlib

from PIL import Image
import pytest

from conftest import load_rule, make_engine
from test_server_integration import (action, client_for, connect, image_bytes, ready_start,
                                     receive, rest, state, upload)
from test_upgrade_a_backend import avatar_upload
from xcard.server import api, network, tunnel
from xcard.server.app import create_app
from xcard.server.rooms import RoomError, RoomManager
from xcard.storage.database import Database
from xcard.storage import media


@pytest.mark.parametrize("endpoint", ["create", "join"])
@pytest.mark.parametrize("token_source", ["header", "body"])
def test_room_profile_requires_ownership(tmp_path, endpoint, token_source):
    async def scenario():
        async with client_for(tmp_path) as client:
            profile = await rest(client, "POST", "/api/v1/profiles", 201, json={"nickname": "Owner"})
            data = {"nickname": "Impersonator", "profile_id": profile["profile"]["id"]}
            path, success = "/api/v1/rooms", 201
            if endpoint == "join":
                host = await rest(client, "POST", path, 201, json={"nickname": "Host"})
                path, success = f"{path}/{host['room_code']}/join", 200
            assert (await rest(client, "POST", path, 401, json=data))["code"] == "unauthorized"
            for token in ("wrong", "", 123):
                invalid = {**data, "profile_token": token}
                status = 401 if token == "" else 403
                assert (await rest(client, "POST", path, status, json=invalid))["code"] == "unauthorized"
            options = {"json": dict(data)}
            if token_source == "header":
                options["headers"] = {"X-Profile-Token": profile["profile_token"]}
            else:
                options["json"]["profile_token"] = profile["profile_token"]
            seat = await rest(client, "POST", path, success, **options)
            manager = client.app[api.ROOMS]
            room = manager.rooms[seat["room_code"]]
            assert room.player(seat["player_id"]).nickname == "Owner"
            assert len(room.players) == (2 if endpoint == "join" else 1)
            assert len(manager.rooms) == 1
    asyncio.run(scenario())


def test_room_manager_auth_duplicate_profile_and_reconnection():
    async def scenario():
        with Database(":memory:") as db:
            profile, token = db.create_profile("Owner")
            manager = RoomManager(db)
            try:
                for credential in (None, "wrong"):
                    with pytest.raises(RoomError) as error:
                        await manager.create_room("Host", profile_id=profile["id"], profile_token=credential)
                    assert error.value.code == "unauthorized"
                host = await manager.create_room("Host", profile_id=profile["id"], profile_token=token,
                                                 rule_definition=load_rule("free_sandbox").model_dump())
                code = host["room_code"]
                with pytest.raises(RoomError) as error:
                    await manager.join_room(code, "Clone", profile_id=profile["id"])
                assert error.value.code == "unauthorized"
                with pytest.raises(RoomError) as error:
                    await manager.join_room(code, "Clone", profile_id=profile["id"], profile_token=token)
                assert (error.value.code, error.value.status) == ("duplicate_profile", 409)
                assert len(manager.rooms[code].players) == 1
                rejoined = await manager.join_room(code, "Reconnect", host["player_id"], host["player_token"])
                assert rejoined["player_id"] == host["player_id"]
                # Credentials continue to work during a match, without a profile token.
                guest = await manager.join_room(code, "Guest")
                await manager.handle_ws_message(code, guest["player_id"], {"type": "set_ready", "ready": True})
                await manager.handle_ws_message(code, host["player_id"], {"type": "start_game"})
                rejoined = await manager.join_room(code, "Reconnect", host["player_id"], host["player_token"],
                                                    profile_id=profile["id"])
                assert rejoined["player_id"] == host["player_id"]
            finally:
                await manager.close()
    asyncio.run(scenario())


def test_duplicate_profile_http_and_reconnection(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            profile = await rest(client, "POST", "/api/v1/profiles", 201, json={"nickname": "Owner"})
            credentials = {"nickname": "Owner", "profile_id": profile["profile"]["id"],
                           "profile_token": profile["profile_token"]}
            host = await rest(client, "POST", "/api/v1/rooms", 201, json=credentials)
            path = f"/api/v1/rooms/{host['room_code']}/join"
            assert (await rest(client, "POST", path, 409, json=credentials))["code"] == "duplicate_profile"
            rejoined = await rest(client, "POST", path, json={"nickname": "Owner", "player_id": host["player_id"],
                                                              "player_token": host["player_token"]})
            assert rejoined["player_id"] == host["player_id"]
            assert len(rejoined["room"]["players"]) == 1
    asyncio.run(scenario())


def test_manual_free_play_bidding_timeout_and_playing_guard():
    engine = make_engine("doudizhu", judging={"mode": "manual_judge", "turn_enforced": False,
                                              "manual_turn_free_play": True, "win_condition": "manual_vote"})
    current = engine.state.current_turn_player_id
    assert engine.handle_timeout(current) == {"kind": "auto_bid", "player_id": current, "score": 0}
    engine.bid(engine.state.current_turn_player_id, 3)
    assert engine.state.phase == "playing"
    assert engine.handle_timeout() is None


def test_manual_free_play_room_bidding_timer():
    async def scenario():
        with Database(":memory:") as db:
            manager = RoomManager(db, timer_scale=0.001)
            try:
                rule = load_rule("doudizhu", judging={"mode": "manual_judge", "turn_enforced": False,
                                                      "manual_turn_free_play": True, "win_condition": "manual_vote"},
                                 timing={"bid_seconds": 5})
                host = await manager.create_room("Host", rule_definition=rule.model_dump())
                code = host["room_code"]
                for name in ("P1", "P2"):
                    guest = await manager.join_room(code, name)
                    await manager.handle_ws_message(code, guest["player_id"], {"type": "set_ready", "ready": True})
                await manager.handle_ws_message(code, host["player_id"], {"type": "start_game"})
                room = manager.rooms[code]
                first_deal_id = room.current_match_id
                async with asyncio.timeout(2):
                    while room.engine.state.phase == "bidding":
                        await asyncio.sleep(0.005)
                assert any(log["action"] == "bid" for log in room.engine.state.action_log)
                assert room.turn_timer_task is None
                assert room.turn_deadline_at is None
                assert room.current_match_id != first_deal_id
            finally:
                await manager.close()
    asyncio.run(scenario())


def test_match_results_atomic_rollback_retry_and_persistence(tmp_path):
    path = tmp_path / "matches.db"
    with Database(path) as db:
        profiles = [db.create_profile(name)[0]["id"] for name in ("Winner", "Loser")]
        results = [(profiles[0], {"result": "win"}, True), (profiles[1], {"result": "loss"}, False)]
        with db._transaction() as connection:
            connection.execute(f"CREATE TRIGGER fail_stats BEFORE UPDATE ON player_profiles "
                               f"WHEN OLD.id='{profiles[1]}' BEGIN SELECT RAISE(ABORT, 'stats failure'); END")
        with pytest.raises(sqlite3.IntegrityError, match="stats failure"):
            db.record_match_results("match1", results)
        assert all(db.get_profile(pid)["games_played"] == 0 for pid in profiles)
        assert db._connection.execute("SELECT count(*) FROM recorded_matches").fetchone()[0] == 0
        with db._transaction() as connection:
            connection.execute("DROP TRIGGER fail_stats")
        assert db.record_match_results("match1", results)
        assert not db.record_match_results("match1", results)
        assert [db.get_profile(pid)["games_won"] for pid in profiles] == [1, 0]
    with Database(path) as db:
        assert not db.record_match_results("match1", results)
        assert all(db.get_profile(pid)["games_played"] == 1 for pid in profiles)
        assert db._connection.execute("SELECT recorded_at FROM recorded_matches").fetchone()[0]


def test_match_results_concurrent_idempotency(tmp_path):
    path = tmp_path / "matches.db"
    with Database(path) as first, Database(path) as second:
        profiles = [first.create_profile(name)[0]["id"] for name in ("A", "B")]
        results = [(pid, {"room_code": "same"}, index == 0) for index, pid in enumerate(profiles)]
        def record(index):
            return (first if index % 2 else second).record_match_results("same_match", results)
        with ThreadPoolExecutor(max_workers=6) as pool:
            assert sum(pool.map(record, range(20))) == 1
        assert all(first.get_profile(pid)["games_played"] == 1 for pid in profiles)


@pytest.mark.parametrize("finish", ["action", "timeout"])
def test_stats_failure_never_blocks_timer_cleanup_or_finished_broadcast(tmp_path, monkeypatch, caplog, finish):
    async def scenario():
        async with client_for(tmp_path, timer_scale=0.02) as client:
            db = client.app[api.DB]
            profile, token = db.create_profile("Host")
            rule = load_rule("run_fast", dealing={"initial_hand_size": 1}, timing={"turn_seconds": 5})
            host = await rest(client, "POST", "/api/v1/rooms", 201,
                              json={"nickname": "Host", "profile_id": profile["id"], "profile_token": token,
                                    "rule_definition": rule.model_dump()})
            code = host["room_code"]
            guest = await rest(client, "POST", f"/api/v1/rooms/{code}/join", json={"nickname": "Guest"})
            sockets = [await connect(client, entry) for entry in (host, guest)]
            for ws in sockets:
                await state(ws, lambda s: all(p["connected"] for p in s["players"]))
            manager = client.app[api.ROOMS]
            room = manager.rooms[code]
            original = db.record_match_results
            attempts = []
            def fail(match_id, results):
                assert room.turn_timer_task is None
                assert room.turn_deadline_at is None
                attempts.append(match_id)
                raise sqlite3.OperationalError("temporary stats failure")
            monkeypatch.setattr(db, "record_match_results", fail)
            snapshots = await ready_start(sockets)
            match_id = room.current_match_id
            assert len(match_id) == 32
            if finish == "action":
                hand = next(p["hand"] for p in snapshots[0]["players"] if p["player_id"] == host["player_id"])
                await sockets[0].send_json({"type": "play_cards", "card_ids": [hand[0]["id"]]})
            for ws in sockets:
                finished = await state(ws, lambda s: s["phase"] == "finished")
                assert finished["turn_deadline_at"] is None
                assert finished["turn_duration_seconds"] is None
            assert attempts == [match_id] and not room.match_recorded
            assert "temporary stats failure" in caplog.text
            monkeypatch.setattr(db, "record_match_results", original)
            await action(sockets, 0, "set_card_face_pack", pack_id="base")
            await action(sockets, 0, "set_card_face_pack", pack_id="base")
            assert room.match_recorded
            assert db.get_profile(profile["id"])["games_played"] == 1
            # Even losing the in-memory flag cannot double-record a match.
            room.match_recorded = False
            await action(sockets, 0, "set_card_face_pack", pack_id="base")
            assert room.match_recorded and db.get_profile(profile["id"])["games_played"] == 1
            await action(sockets, 0, "restart_game", mode="rematch")
            assert room.current_match_id != match_id and len(room.current_match_id) == 32
            rematch_id = room.current_match_id
            await action(sockets, 0, "restart_game")
            assert room.current_match_id is None
            await ready_start(sockets)
            assert room.current_match_id not in (None, rematch_id, match_id)
    asyncio.run(scenario())


def oversized_png_header():
    raw = bytearray(image_bytes())
    raw[16:24] = struct.pack(">II", 5001, 5000)
    raw[29:33] = struct.pack(">I", zlib.crc32(raw[12:29]))
    return bytes(raw)


@pytest.mark.parametrize("kind", ["face", "avatar"])
def test_pixel_cap_rejects_headers_before_verify_or_decode(tmp_path, monkeypatch, kind):
    with Database(":memory:") as db:
        raw = oversized_png_header()
        def unexpected(*args, **kwargs):
            pytest.fail("Oversized image reached verification or pixel decoding")
        monkeypatch.setattr(Image.Image, "load", unexpected)
        monkeypatch.setattr("PIL.PngImagePlugin.PngImageFile.verify", unexpected)
        with pytest.raises(ValueError, match="^Invalid or unsafe image$"):
            if kind == "face":
                media.save_card_face_image("pack", "A", raw, tmp_path)
            else:
                profile, _ = db.create_profile("Avatar")
                media.save_profile_avatar(db, profile["id"], raw, tmp_path)
        assert not list(tmp_path.rglob("*.webp"))


@pytest.mark.parametrize("kind", ["face", "avatar"])
def test_upload_processing_keeps_websocket_and_timer_responsive(tmp_path, monkeypatch, kind):
    async def scenario():
        started, release = threading.Event(), threading.Event()
        loop_thread = threading.get_ident()
        async with client_for(tmp_path, timer_scale=0.02) as client:
            profile = await rest(client, "POST", "/api/v1/profiles", 201, json={"nickname": "Avatar"})
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Faces"})
            rule = load_rule("run_fast", timing={"turn_seconds": 5, "timeout_action": "notify_only"})
            host = await rest(client, "POST", "/api/v1/rooms", 201,
                              json={"nickname": "Host", "rule_definition": rule.model_dump()})
            guest = await rest(client, "POST", f"/api/v1/rooms/{host['room_code']}/join", json={"nickname": "Guest"})
            sockets = [await connect(client, entry) for entry in (host, guest)]
            for ws in sockets:
                await state(ws, lambda s: all(p["connected"] for p in s["players"]))
            original = api.save_pack_card_face if kind == "face" else api.save_profile_avatar
            def slow(*args, **kwargs):
                assert threading.get_ident() != loop_thread
                started.set()
                assert release.wait(3), "Image worker was not released"
                return original(*args, **kwargs)
            monkeypatch.setattr(api, "save_pack_card_face" if kind == "face" else "save_profile_avatar", slow)
            if kind == "face":
                request = asyncio.create_task(upload(client, pack["id"], image_bytes()))
            else:
                request = asyncio.create_task(avatar_upload(client, f"/api/v1/profiles/{profile['profile']['id']}/avatar",
                                                            profile["profile_token"], image_bytes()))
            try:
                assert await asyncio.to_thread(started.wait, 1)
                await ready_start(sockets)
                await sockets[0].send_json({"type": "ping"})
                await asyncio.wait_for(receive(sockets[0], "pong"), 0.5)
                await asyncio.wait_for(state(sockets[1], lambda s: s["turn_deadline_at"] is None), 1)
                assert not request.done()
            finally:
                release.set()
                await request
    asyncio.run(scenario())


@pytest.mark.parametrize("kind", ["face", "avatar"])
def test_oversized_pixel_upload_is_clean_http_error(tmp_path, kind):
    async def scenario():
        async with client_for(tmp_path) as client:
            if kind == "face":
                pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Safe"})
                response = await upload(client, pack["id"], oversized_png_header(), 400)
                assert not client.app[api.DB].get_card_face_pack(pack["id"])["faces"]
            else:
                profile, token = client.app[api.DB].create_profile("Safe")
                response = await avatar_upload(client, f"/api/v1/profiles/{profile['id']}/avatar", token,
                                               oversized_png_header(), 400)
                assert client.app[api.DB].get_profile(profile["id"])["avatar_url"] is None
            assert response["error"] == "Invalid or unsafe image"
            assert not list((tmp_path / "uploads").rglob("*.webp"))
    asyncio.run(scenario())


@pytest.mark.parametrize("kind", ["face", "avatar"])
@pytest.mark.parametrize("operation", ["replace", "remove"])
def test_locked_old_media_is_nonfatal_retryable_and_refreshes_rooms(tmp_path, monkeypatch, kind, operation):
    async def scenario():
        monkeypatch.setattr(media, "_pending_cleanup", deque())
        async with client_for(tmp_path) as client:
            profile, token = client.app[api.DB].create_profile("Owner")
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Faces"})
            host = await rest(client, "POST", "/api/v1/rooms", 201,
                              json={"nickname": "Owner", "profile_id": profile["id"], "profile_token": token,
                                    "card_face_pack_id": pack["id"]})
            ws = await connect(client, host)
            await state(ws)
            if kind == "face":
                previous = (await upload(client, pack["id"], image_bytes()))["faces"]["A"]
                old_path = client.app[api.UPLOADS] / pack["id"] / Path(previous).name
            else:
                path = f"/api/v1/profiles/{profile['id']}/avatar"
                previous = (await avatar_upload(client, path, token, image_bytes()))["profile"]["avatar_url"]
                old_path = client.app[api.AVATARS] / Path(previous).name
            await state(ws)
            unlink = Path.unlink
            def locked(path, *args, **kwargs):
                if path == old_path:
                    raise PermissionError("Windows sharing lock")
                return unlink(path, *args, **kwargs)
            with monkeypatch.context() as scoped:
                scoped.setattr(Path, "unlink", locked)
                if kind == "face":
                    if operation == "replace":
                        changed = (await upload(client, pack["id"], image_bytes()))["faces"]["A"]
                    else:
                        await rest(client, "DELETE", f"/api/v1/card-faces/{pack['id']}/faces/A")
                        changed = None
                else:
                    if operation == "replace":
                        changed = (await avatar_upload(client, path, token, image_bytes()))["profile"]["avatar_url"]
                    else:
                        await rest(client, "DELETE", path, headers={"X-Profile-Token": token})
                        changed = None
                snapshot = await state(ws)
                seat = snapshot["players"][0]
                actual = seat["card_face_faces"].get("A") if kind == "face" else seat["avatar_url"]
                assert actual == changed and actual != previous
                assert old_path.exists() and old_path.resolve() in media.pending_cleanup_paths()
                assert media.retry_pending_cleanup() == 1
            # Any subsequent media save retries queued files after the lock releases.
            await upload(client, pack["id"], image_bytes())
            assert not old_path.exists() and media.pending_cleanup_paths() == ()
    asyncio.run(scenario())


def test_cleanup_queue_is_bounded_and_deduplicated(tmp_path, monkeypatch):
    monkeypatch.setattr(media, "_pending_cleanup", deque())
    monkeypatch.setattr(media, "_CLEANUP_LIMIT", 2)
    def locked(*args, **kwargs):
        raise OSError("locked")
    with monkeypatch.context() as scoped:
        scoped.setattr(Path, "unlink", locked)
        for index in (0, 0, 1, 2):
            media._delete_or_defer(tmp_path / str(index))
        assert len(media.pending_cleanup_paths()) == 2
        assert media.retry_pending_cleanup() == 2
    assert media.retry_pending_cleanup() == 0


@pytest.mark.parametrize("fmt", ["PNG", "GIF"])
def test_palette_avatar_transparency_survives_conversion(tmp_path, fmt):
    with Image.new("P", (32, 32), 0) as image:
        image.putpalette([0, 0, 0, 255, 0, 0] + [0] * 762)
        image.paste(1, (16, 0, 32, 32))
        buffer = BytesIO()
        image.save(buffer, format=fmt, transparency=0)
    with Database(":memory:") as db:
        profile, _ = db.create_profile("Transparent")
        saved = media.save_profile_avatar(db, profile["id"], buffer.getvalue(), tmp_path)
        with Image.open(tmp_path / Path(saved["avatar_url"]).name) as decoded:
            assert decoded.mode == "RGBA"
            assert decoded.getpixel((10, 128))[3] == 0
            assert decoded.getpixel((240, 128))[3] == 255


@pytest.mark.parametrize("encoding", ["gbk", "utf-8", "unknown-codec"])
@pytest.mark.parametrize("socket_discovery", [True, False])
def test_ipconfig_adds_localized_lan_and_mesh_interfaces(monkeypatch, encoding, socket_discovery):
    output = ("以太网适配器 以太网:\n   IPv4 地址 . . . : 192.168.1.20\n"
              "无线局域网适配器 WLAN:\n   IPv4 地址 . . . : 10.3.47.237\n"
              "以太网适配器 Meta:\n   IPv4 地址 . . . : 198.18.0.1\n"
              "以太网适配器 Tailscale:\n   IPv4 地址 . . . : 100.88.1.2\n")
    def offline(*args, **kwargs):
        raise OSError("offline")
    monkeypatch.setattr(network.socket, "socket", offline)
    monkeypatch.setattr(network.socket, "getaddrinfo", lambda *args: [(None, None, None, None, ("10.9.8.7", 0))]
                        if socket_discovery else [])
    monkeypatch.setattr(network, "os", SimpleNamespace(name="nt"))
    monkeypatch.setattr(network.locale, "getpreferredencoding", lambda do_setlocale: encoding)
    raw = output.encode("utf-8" if encoding == "unknown-codec" else encoding)
    monkeypatch.setattr(network.subprocess, "run", lambda *args, **kwargs: SimpleNamespace(stdout=raw))
    discovered = network.discover_interfaces()
    assert dict(discovered)["192.168.1.20"] == "以太网适配器 以太网"
    assert dict(discovered)["10.3.47.237"] == "无线局域网适配器 WLAN"
    assert dict(discovered)["100.88.1.2"] == "以太网适配器 Tailscale"
    info = network.network_info(8000, interfaces=discovered)
    assert "http://10.3.47.237:8000" in info["lan_urls"]
    assert "http://192.168.1.20:8000" in info["lan_urls"]
    assert info["vpn_mesh_urls"] == ["http://100.88.1.2:8000"]
    assert info["virtual_nics_filtered"] == ["198.18.0.1"]


@pytest.mark.parametrize("host,target", [("0.0.0.0", "127.0.0.1"), ("", "127.0.0.1"),
                                         ("::", "[::1]"), ("10.3.47.237", "10.3.47.237"),
                                         ("::1", "[::1]"), ("2001:db8::1", "[2001:db8::1]")])
@pytest.mark.parametrize("provider", ["cloudflared", "localhost.run"])
def test_tunnel_forwards_to_actual_bind_address(host, target, provider):
    manager = tunnel.TunnelManager(9123, provider, host=host)
    manager.provider = provider
    expected = f"http://{target}:9123" if provider == "cloudflared" else f"80:{target}:9123"
    assert expected in manager._command()
    assert expected in manager._command(http2=True)


def test_app_and_cli_pass_bind_host_to_tunnel(tmp_path, monkeypatch):
    import xcard.__main__ as launcher
    app = create_app(db_path=tmp_path / "unused.db", host="10.3.47.237", tunnel="cloudflared")
    assert app[api.TUNNEL].host == "10.3.47.237"
    calls = []
    monkeypatch.setattr(launcher, "create_app", lambda **kwargs: calls.append(kwargs) or object())
    monkeypatch.setattr(launcher.web, "run_app", lambda *args, **kwargs: None)
    monkeypatch.setattr(sys, "argv", ["xcard", "--host", "::1"])
    launcher.main()
    assert calls[0]["host"] == "::1"


class TunnelProcess:
    """A process whose wait completes only after its output has drained."""

    def __init__(self, output=b"", *, reader_error=False, stuck_reader=False, ignore_terminate=False):
        self.returncode = None
        self.terminated = False
        self.killed = False
        self.reader_error, self.stuck_reader = reader_error, stuck_reader
        self.ignore_terminate = ignore_terminate
        self.stdout = self
        self.chunks = deque(output[index:index + 8192] for index in range(0, len(output), 8192))
        self.ready, self.drained = asyncio.Event(), asyncio.Event()
        self.read_sizes = []
        self._transport = SimpleNamespace(close=self.close_transport)
        self.transport_closed = False
        self.read_total = 0

    async def read(self, size):
        self.read_sizes.append(size)
        if self.reader_error:
            raise RuntimeError("reader failed")
        while True:
            if self.chunks:
                chunk = self.chunks.popleft()
                self.read_total += len(chunk)
                await asyncio.sleep(0)
                return chunk
            if self.returncode is not None and not self.stuck_reader:
                self.drained.set()
                return b""
            self.ready.clear()
            await self.ready.wait()

    def terminate(self):
        self.terminated = True
        if not self.ignore_terminate:
            self.returncode = 0
            self.ready.set()

    def kill(self):
        self.killed = True
        self.returncode = -9
        self.ready.set()

    async def wait(self):
        await self.drained.wait()
        return self.returncode

    def close_transport(self):
        self.transport_closed = True
        self.drained.set()
        self.ready.set()


@pytest.mark.parametrize("provider", ["cloudflared", "localhost.run"])
def test_tunnel_drains_oversized_lines_and_detects_chunk_split_url(monkeypatch, provider):
    async def scenario():
        url = b"https://chunk-split.trycloudflare.com" if provider == "cloudflared" else b"https://chunk-split.lhr.life"
        prefix = b"x" * (8192 * 40 - 12)
        output = prefix + url + b"\n" + b"y" * 400_000
        process = TunnelProcess(output)
        async def spawn(*args, **kwargs):
            return process
        monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
        monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", spawn)
        manager = tunnel.TunnelManager(8000, provider)
        try:
            await manager.start()
            async with asyncio.timeout(2):
                while manager.status != "running" or process.chunks:
                    await asyncio.sleep(0)
            assert manager.public_url == url.decode()
            assert set(process.read_sizes) == {8192}
        finally:
            await asyncio.wait_for(manager.stop(), 0.5)
        assert process.read_total == len(output)
        assert process.terminated and process.transport_closed and process.drained.is_set()
        assert manager.task is None and manager.process is None
    asyncio.run(scenario())


def test_tunnel_reader_error_terminates_and_reaps_child(monkeypatch):
    async def scenario():
        process = TunnelProcess(reader_error=True)
        async def spawn(*args, **kwargs):
            return process
        monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
        monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", spawn)
        manager = tunnel.TunnelManager(8000, "cloudflared")
        await manager.start()
        await asyncio.wait_for(manager.task, 0.5)
        assert manager.status == "error" and "reader failed" in manager.error
        assert process.terminated and process.returncode is not None and process.transport_closed
        await manager.stop()
    asyncio.run(scenario())


def test_real_tunnel_child_large_output_and_shutdown_leave_no_transport(monkeypatch):
    async def scenario():
        spawn = asyncio.create_subprocess_exec
        program = ("import sys,time; sys.stdout.buffer.write(b'x'*1_000_000); sys.stdout.flush(); "
                   "sys.stderr.write('https://local-child.trycloudflare.com\\n'); sys.stderr.flush(); time.sleep(30)")
        async def local_spawn(*args, **kwargs):
            return await spawn(sys.executable, "-c", program, **kwargs)
        monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
        monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", local_spawn)
        manager = tunnel.TunnelManager(8000, "cloudflared")
        try:
            await manager.start()
            async with asyncio.timeout(5):
                while manager.status != "running":
                    await asyncio.sleep(0.005)
            process, task = manager.process, manager.task
            assert manager.public_url == "https://local-child.trycloudflare.com"
            await asyncio.wait_for(manager.stop(), 1)
            assert process.returncode is not None and process._transport.is_closing()
            assert task.done() and manager.process is None and manager.task is None
        finally:
            await manager.stop()
    asyncio.run(scenario())


@pytest.mark.parametrize("failure", ["stuck_reader", "ignore_terminate", "cancel_stop"])
def test_tunnel_stop_fallback_closes_transport_and_reaps(monkeypatch, failure):
    async def scenario():
        process = TunnelProcess(stuck_reader=failure != "ignore_terminate",
                                ignore_terminate=failure == "ignore_terminate")
        async def spawn(*args, **kwargs):
            return process
        monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
        monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", spawn)
        manager = tunnel.TunnelManager(8000, "cloudflared")
        manager.STOP_TIMEOUT = 0.02
        await manager.start()
        while manager.process is None:
            await asyncio.sleep(0)
        task = manager.task
        stopping = asyncio.create_task(manager.stop())
        if failure == "cancel_stop":
            while not process.terminated:
                await asyncio.sleep(0)
            stopping.cancel()
            with pytest.raises(asyncio.CancelledError):
                await asyncio.wait_for(stopping, 0.5)
        else:
            await asyncio.wait_for(stopping, 0.5)
        assert process.transport_closed and process.returncode is not None
        assert process.killed == (failure == "ignore_terminate")
        assert task.done() and manager.process is None and manager.task is None
    asyncio.run(scenario())


def test_tunnel_url_chunk_boundary_does_not_accept_spoofed_suffix():
    async def scenario():
        chunks = deque([b"https://fake.trycloudflare.com", b".evil.example\n", b""])
        class Output:
            async def read(self, size):
                return chunks.popleft()
        manager = tunnel.TunnelManager(8000, "cloudflared")
        manager.provider = "cloudflared"
        await manager._read_output(SimpleNamespace(stdout=Output()))
        assert manager.public_url is None
    asyncio.run(scenario())


@pytest.mark.parametrize("trusted", [None, set(), {"10.0.0.1"}, {"127.0.0.1"}])
def test_forwarded_origin_only_uses_rightmost_hop_of_trusted_proxy(trusted):
    headers = {"X-Forwarded-Proto": "http, https", "X-Forwarded-Host": "attacker.example, proxy.example"}
    expected = "https://proxy.example" if trusted == {"127.0.0.1"} else None
    info = network.network_info(8000, interfaces=[], headers=headers, remote="127.0.0.1", trusted_proxies=trusted)
    assert info["public_url"] == expected
    assert network.forwarded_origin(headers, trusted_proxies={"127.0.0.1"}) is None


@pytest.mark.parametrize("trusted", [set(), {"127.0.0.1"}, {"192.0.2.1"}])
def test_server_info_proxy_trust_defaults_and_spoof_resistance(tmp_path, trusted):
    async def scenario():
        async with client_for(tmp_path, trusted_proxies=trusted, host="127.0.0.1") as client:
            info = await rest(client, "GET", "/api/v1/server-info", headers={
                "X-Forwarded-Proto": "http, https", "X-Forwarded-Host": "spoof.example, trusted.example"})
            assert info["public_url"] == ("https://trusted.example" if trusted == {"127.0.0.1"} else None)
    asyncio.run(scenario())


@pytest.mark.parametrize("env,flag,expected", [(None, [], set()), ("false", [], set()),
                                              ("true", [], {"127.0.0.1", "::1"}),
                                              (None, ["--trust-proxy"], {"127.0.0.1", "::1"}),
                                              ("true", ["--trust-proxy", "10.0.0.2"], {"10.0.0.2"})])
def test_trusted_proxy_cli_and_app_configuration(tmp_path, monkeypatch, env, flag, expected):
    import xcard.__main__ as launcher
    monkeypatch.delenv("XCARD_TRUST_PROXY", raising=False)
    if env is not None:
        monkeypatch.setenv("XCARD_TRUST_PROXY", env)
    app = create_app(db_path=tmp_path / "unused.db")
    assert app[api.TRUSTED_PROXIES] == network.parse_trusted_proxies(env)
    calls = []
    monkeypatch.setattr(launcher, "network_info", lambda *args, **kwargs: dict(local_urls=[], lan_urls=[], vpn_mesh_urls=[], public_url=None))
    monkeypatch.setattr(launcher, "create_app", lambda **kwargs: calls.append(kwargs) or object())
    monkeypatch.setattr(launcher.web, "run_app", lambda *args, **kwargs: None)
    monkeypatch.setattr(sys, "argv", ["xcard", *flag])
    launcher.main()
    assert calls[0]["trusted_proxies"] == expected


@pytest.mark.parametrize("url", ["https://example.com\\evil", "https://example.com\\@evil.test",
                                 "https://@example.com", "https://user@example.com", "https://bad_host.example",
                                 "https://bad%2ehost.example", "https://bad!host.example", "https://-bad.example",
                                 "https://bad-.example", "https://bad..example", "https://example.com:",
                                 "https://example.com/a b", "https://[::1]garbage", "https://exa\tmple.com"])
def test_public_url_strict_authority_validation(url):
    with pytest.raises(ValueError):
        network.normalize_public_url(url)


@pytest.mark.parametrize("url", ["https://cards.example.com/", "http://localhost:8000", "https://10.3.47.237:443",
                                 "http://[::1]:8000", "https://[2001:db8::1]/cards", "https://例子.测试/cards"])
def test_public_url_valid_authorities(url):
    assert network.normalize_public_url(url) == url.rstrip("/")
