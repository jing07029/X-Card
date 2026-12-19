"""Regression coverage for the Phase 2 transport, API, and lifecycle review."""

import asyncio
from contextlib import asynccontextmanager
import json
import logging
from pathlib import Path
import sqlite3
from unittest.mock import patch

from aiohttp import WSServerHandshakeError
from aiohttp.http_exceptions import HttpProcessingError, InvalidHeader, LineTooLong
from aiohttp.test_utils import TestClient, TestServer
import pytest

from xcard.server import api
from xcard.server.app import SafeAccessLogger, create_app
from xcard.server.rooms import RoomManager
from xcard.storage.database import Database
from test_server_integration import client_for, connect, image_bytes, receive, rest, table


ROOT = Path(__file__).resolve().parents[1]


@asynccontextmanager
async def managed_room(count=3, rule_id="free_sandbox"):
    with Database(":memory:") as db:
        db.seed_official_presets(ROOT / "presets")
        manager = RoomManager(db)
        host = await manager.create_room("Host", rule_id=rule_id)
        code = host["room_code"]
        credentials = [host]
        for index in range(1, count):
            credentials.append(await manager.join_room(code, f"P{index}"))
        try:
            yield manager, manager.rooms[code], credentials
        finally:
            await manager.close()


class Socket:
    """Controllable transport which also asserts no network I/O under a lock."""

    def __init__(self, room, *, stall_send=False, stall_close=False, failure=False):
        self.room = room
        self.messages = asyncio.Queue()
        self.started = asyncio.Event()
        self.close_started = asyncio.Event()
        self.release = asyncio.Event()
        self.stall_send, self.stall_close, self.failure = stall_send, stall_close, failure

    async def send_json(self, message):
        assert not self.room.lock.locked(), "Socket send under room.lock"
        self.started.set()
        if self.stall_send:
            await self.release.wait()
        if self.failure:
            raise ConnectionResetError("Transport failed")
        await self.messages.put(message)

    async def close(self, **kwargs):
        assert not self.room.lock.locked(), "Socket close under room.lock"
        self.close_args = kwargs
        self.close_started.set()
        if self.stall_close:
            await self.release.wait()

    async def next(self, kind, predicate=lambda message: True):
        async with asyncio.timeout(1):
            while True:
                message = await self.messages.get()
                if message["type"] == kind and predicate(message):
                    return message


def test_slow_socket_never_blocks_mutations_replacement_or_shutdown():
    async def scenario():
        async with managed_room() as (manager, room, creds):
            manager.CLOSE_TIMEOUT = 0.03
            slow = Socket(room, stall_send=True, stall_close=True)
            fast = Socket(room)
            host, peer = [c["player_id"] for c in creds[:2]]
            await manager.attach_ws(room.room_code, host, slow)
            await asyncio.wait_for(slow.started.wait(), 1)
            await asyncio.wait_for(manager.attach_ws(room.room_code, peer, fast), 0.2)
            await fast.next("room_state")
            await asyncio.wait_for(manager.handle_ws_message(
                room.room_code, peer, {"type": "set_ready", "ready": True}), 0.2)
            await fast.next("room_state", lambda m: m["state"]["players"][1]["ready"])
            replacement = Socket(room)
            await asyncio.wait_for(manager.attach_ws(room.room_code, host, replacement), 0.2)
            await replacement.next("room_state")
            await asyncio.wait_for(slow.close_started.wait(), 1)
            # Strict per-socket ordering, including snapshots and events.
            for text in ("first", "second", "third"):
                await manager.handle_ws_message(room.room_code, peer, {"type": "chat", "text": text})
            assert [(await replacement.next("chat_message"))["message"]["text"]
                    for _ in range(3)] == ["first", "second", "third"]
            await manager.detach_ws(room.room_code, host, slow)
            assert room.sockets[host] is replacement and room.player(host).connected
            await asyncio.wait_for(manager.close(), 0.3)
            assert not manager._tasks
    asyncio.run(scenario())


@pytest.mark.parametrize("failure", [True, False], ids=["exception", "timeout"])
def test_failed_sends_broadcast_corrective_presence(failure):
    async def scenario():
        async with managed_room() as (manager, room, creds):
            manager.SEND_TIMEOUT = 0.03
            watcher, failed = Socket(room), Socket(room, stall_send=not failure, failure=failure)
            observer, target = [c["player_id"] for c in creds[:2]]
            await manager.attach_ws(room.room_code, observer, watcher)
            await manager.attach_ws(room.room_code, target, failed)
            await asyncio.wait_for(failed.close_started.wait(), 1)
            assert failed.close_args == {"code": 1011, "message": b"send_failed"}
            online = await watcher.next("room_state", lambda m: m["state"]["players"][1]["connected"])
            assert online["state"]["players"][1]["connected"]
            await watcher.next("room_state", lambda m: not m["state"]["players"][1]["connected"])
            assert not room.player(target).connected and target not in room.sockets
    asyncio.run(scenario())


def test_queue_overflow_is_bounded_and_cannot_clobber_replacement():
    async def scenario():
        async with managed_room() as (manager, room, creds):
            pid = creds[0]["player_id"]
            slow = Socket(room, stall_send=True)
            await manager.attach_ws(room.room_code, pid, slow)
            await slow.started.wait()
            sender = room.senders[pid]
            async with room.lock:
                for _ in range(100):
                    await manager._send(room, pid, {"type": "pong"})
                assert sender.queue.qsize() == sender.queue.maxsize == 64
                assert sender.failing
            replacement = Socket(room)
            await manager.attach_ws(room.room_code, pid, replacement)
            await replacement.next("room_state")
            # A queued failure for the previous generation must be harmless.
            await manager._send_failed(room, pid, sender)
            assert room.sockets[pid] is replacement and room.player(pid).connected
    asyncio.run(scenario())


def test_shutdown_cancels_current_stalled_senders_and_bounds_closes():
    async def scenario():
        async with managed_room() as (manager, room, creds):
            manager.CLOSE_TIMEOUT = 0.03
            sockets = [Socket(room, stall_send=True, stall_close=True) for _ in creds]
            for cred, ws in zip(creds, sockets):
                await manager.attach_ws(room.room_code, cred["player_id"], ws)
            await asyncio.gather(*(ws.started.wait() for ws in sockets))
            await asyncio.wait_for(manager.close(), 0.3)
            assert all(ws.close_started.is_set() for ws in sockets)
            assert not room.sockets and not room.senders and not manager._tasks
    asyncio.run(scenario())


def test_snapshot_event_order_and_snapshot_isolation():
    async def scenario():
        async with managed_room() as (manager, room, creds):
            pid = creds[1]["player_id"]
            ws = Socket(room)
            await manager.attach_ws(room.room_code, pid, ws)
            await ws.next("room_state")
            # Queue both mutations before the writer runs. Earlier snapshots
            # must keep their values and precede their corresponding events.
            for ready in (True, False):
                await manager.handle_ws_message(room.room_code, pid, {"type": "set_ready", "ready": ready})
            for ready in (True, False):
                snapshot = await asyncio.wait_for(ws.messages.get(), 1)
                event = await asyncio.wait_for(ws.messages.get(), 1)
                assert snapshot["type"] == "room_state"
                assert snapshot["state"]["players"][1]["ready"] is ready
                assert event["type"] == "event" and event["event"]["kind"] == "set_ready"
    asyncio.run(scenario())


@pytest.mark.parametrize("mode", ["lobby", "rematch"])
def test_restart_purges_departed_seats_and_reindexes(mode):
    async def scenario():
        async with managed_room(4) as (manager, room, creds):
            host = creds[0]["player_id"]
            room.engine.start_game(host)
            await manager.handle_ws_message(room.room_code, creds[1]["player_id"], {"type": "leave_room"})
            assert len(room.players) == 4
            await manager.handle_ws_message(room.room_code, host, {"type": "restart_game", "mode": mode})
            retained = [creds[i]["player_id"] for i in (0, 2, 3)]
            assert [p.player_id for p in room.players] == retained
            assert [p.seat_index for p in room.players] == [0, 1, 2]
            assert [p.seat_index for p in room.engine.state.players] == [0, 1, 2]
            assert room.host_player_id == host
            assert room.engine.state.phase == ("lobby" if mode == "lobby" else "playing")
    asyncio.run(scenario())


def test_rematch_eligibility_uses_retained_seats():
    async def scenario():
        async with managed_room(rule_id="doudizhu") as (manager, room, creds):
            host = creds[0]["player_id"]
            ws = Socket(room)
            await manager.attach_ws(room.room_code, host, ws)
            room.engine.start_game(host)
            await manager.handle_ws_message(room.room_code, creds[2]["player_id"], {"type": "leave_room"})
            await manager.handle_ws_message(room.room_code, host, {"type": "restart_game", "mode": "rematch"})
            assert "Player count" in (await ws.next("error"))["message"]
            assert room.engine.state.phase == "bidding"
    asyncio.run(scenario())


@pytest.mark.parametrize("connected", [False, True])
def test_active_host_leave_transfers_to_non_departed_successor(connected):
    async def scenario():
        async with managed_room() as (manager, room, creds):
            host, offline, online = [c["player_id"] for c in creds]
            if connected:
                await manager.attach_ws(room.room_code, online, Socket(room))
            room.engine.start_game(host)
            await manager.handle_ws_message(room.room_code, host, {"type": "leave_room"})
            assert room.host_player_id == (online if connected else offline)
            # Departed seats must never receive authority again.
            await manager.handle_ws_message(room.room_code, room.host_player_id, {"type": "leave_room"})
            assert not room.player(room.host_player_id).explicitly_left
            remaining = room.host_player_id
            await manager.handle_ws_message(room.room_code, remaining, {"type": "leave_room"})
            assert room.room_code not in manager.rooms
    asyncio.run(scenario())


@pytest.mark.parametrize("via_rest", [False, True], ids=["attach", "rejoin"])
def test_reconnect_repairs_departed_host(via_rest):
    async def scenario():
        async with managed_room() as (manager, room, creds):
            room.players[0].explicitly_left = True
            pid = creds[2]["player_id"]
            if via_rest:
                await manager.join_room(room.room_code, "ignored", pid, creds[2]["player_token"])
            else:
                await manager.attach_ws(room.room_code, pid, Socket(room))
            assert room.host_player_id == pid
    asyncio.run(scenario())


@pytest.mark.parametrize("case", ["preamble_line", "preamble_total", "header_line", "header_total", "aggregate", "file"])
def test_chunked_multipart_size_limits_are_atomic(tmp_path, case):
    async def scenario():
        async with client_for(tmp_path) as client:
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Bounds"})
            preamble = b""
            headers = b'Content-Disposition: form-data; name="file"; filename="face.png"\r\n'
            data, epilogue = image_bytes(), b""
            if case == "preamble_line":
                preamble = b"x" * 9000 + b"\r\n"
            elif case == "preamble_total":
                preamble = b"preamble\r\n" * 8000
            elif case == "header_line":
                headers += b"X-Large: " + b"x" * 9000 + b"\r\n"
            elif case == "header_total":
                headers += b"X-Header: " + b"x" * 1000 + b"\r\n"
                headers *= 70
            elif case == "aggregate":
                epilogue = b"\r\n\r\n" + b"x" * (6 * 1024 * 1024)
            elif case == "file":
                data = b"x" * (5 * 1024 * 1024 + 1)
            raw = preamble + b"--bound\r\n" + headers + b"\r\n" + data + b"\r\n--bound--\r\n" + epilogue

            async def chunks():
                for start in range(0, len(raw), 4093):
                    yield raw[start:start + 4093]
            result = await rest(client, "POST", f"/api/v1/card-faces/{pack['id']}/faces/A", 413,
                                data=chunks(), headers={"Content-Type": "multipart/form-data; boundary=bound"})
            assert result["code"] == "file_too_large"
            assert not client.app[api.DB].get_card_face_pack(pack["id"])["faces"]
            assert not (tmp_path / "uploads/card_faces" / pack["id"]).exists()
    asyncio.run(scenario())


@pytest.mark.parametrize("body,content_type", [
    (b"--b\r\nContent-Type: multipart/mixed; boundary=inner\r\n\r\n--inner--\r\n--b--\r\n", "multipart/form-data; boundary=b"),
    (b"--b\r\nMalformed header\r\n\r\ndata\r\n--b--\r\n", "multipart/form-data; boundary=b"),
    (b'--b\r\nContent-Disposition: form-data; name="file"; filename="x.png"\r\n\r\ntruncated', "multipart/form-data; boundary=b"),
    (b"", "multipart/form-data"),
    (b'--b\r\nContent-Disposition: form-data; name="file"; name="again"\r\n\r\nx\r\n--b--\r\n', "multipart/form-data; boundary=b"),
    (b'--b\r\nContent-Disposition: form-data; name=file; filename*=bad\r\n\r\nx\r\n--b--\r\n', "multipart/form-data; boundary=b"),
], ids=["nested", "invalid-header", "truncated", "missing-boundary", "invalid-disposition", "invalid-parameter"])
def test_malformed_and_nested_multipart_are_json_400(tmp_path, body, content_type):
    async def scenario():
        async with client_for(tmp_path) as client:
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Malformed"})
            result = await rest(client, "POST", f"/api/v1/card-faces/{pack['id']}/faces/A", 400,
                                data=body, headers={"Content-Type": content_type})
            assert result["code"] == "invalid_request"
    asyncio.run(scenario())


@pytest.mark.parametrize("error", [InvalidHeader("bad"), LineTooLong("header", "8192", "8193"),
                                  LookupError("encoding"), UnicodeDecodeError("utf8", b"\xff", 0, 1, "bad"),
                                  ValueError("multipart"), HttpProcessingError(code=400)])
def test_multipart_parser_errors_are_client_errors(tmp_path, error):
    async def broken_next(self):
        raise error

    async def scenario():
        async with client_for(tmp_path) as client:
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Errors"})
            with patch.object(api.MultipartReader, "next", broken_next):
                result = await rest(client, "POST", f"/api/v1/card-faces/{pack['id']}/faces/A", 400,
                                    data=b"--b--\r\n", headers={"Content-Type": "multipart/form-data; boundary=b"})
                assert result["code"] == "invalid_request"
    asyncio.run(scenario())


@pytest.mark.parametrize("body,content_type", [
    (b"{", "application/json"),
    (b'{"nickname":"\xff"}', "application/json"),
    (b"{}", "application/json; charset=unknown-encoding"),
    (("[" * 10000 + "0" + "]" * 10000).encode(), "application/json"),
    (("1" * 5000).encode(), "application/json"),
], ids=["syntax", "unicode", "charset", "recursion", "integer-limit"])
def test_rest_json_decoding_errors(tmp_path, body, content_type):
    async def scenario():
        async with client_for(tmp_path) as client:
            result = await rest(client, "POST", "/api/v1/rooms", 400, data=body,
                                headers={"Content-Type": content_type})
            assert result["code"] == "invalid_json"
    asyncio.run(scenario())


def test_ws_invalid_json_errors_preserve_connection(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            _, _, sockets = await table(client, "free_sandbox", 2)
            for invalid in ("{", "[" * 10000 + "0" + "]" * 10000, "1" * 5000):
                await sockets[0].send_str(invalid)
                assert (await receive(sockets[0], "error"))["code"] == "invalid_json"
                await sockets[0].send_json({"type": "ping"})
                await receive(sockets[0], "pong")
            original_loads = json.loads

            def decode_error(value, *args, **kwargs):
                if value == '"unicode-test"':
                    raise UnicodeDecodeError("utf8", b"\xff", 0, 1, "bad")
                return original_loads(value, *args, **kwargs)

            with patch.object(api.json, "loads", decode_error):
                await sockets[0].send_str('"unicode-test"')
                assert (await receive(sockets[0], "error"))["code"] == "invalid_json"
                await sockets[0].send_json({"type": "ping"})
                await receive(sockets[0], "pong")
    asyncio.run(scenario())


def test_access_logs_redact_successful_and_rejected_handshakes(tmp_path, caplog):
    async def scenario():
        app = create_app(db_path=tmp_path / "logs.db")
        access_log = logging.getLogger("xcard.test.access")
        # Prime aiohttp's default format cache: safe logging must also work
        # when another server already instantiated the standard AccessLogger.
        from aiohttp.web_log import AccessLogger
        AccessLogger(access_log, AccessLogger.LOG_FORMAT)
        server = TestServer(app)
        await server.start_server(access_log_class=SafeAccessLogger, access_log=access_log)
        async with TestClient(server) as client:
            cred = await rest(client, "POST", "/api/v1/rooms", 201, json={"nickname": "Host"})
            ws = await connect(client, cred)
            await receive(ws, "room_state")
            await ws.close()
            with pytest.raises(WSServerHandshakeError):
                await client.ws_connect(f"/ws/rooms/{cred['room_code']}", params={
                    "player_id": cred["player_id"], "token": "rejected-secret"})
        logs = [r for r in caplog.records if r.name == access_log.name and "/ws/rooms/" in r.getMessage()]
        assert len(logs) == 2
        assert any(' 101 ' in r.getMessage() for r in logs)
        assert any(' 403 ' in r.getMessage() for r in logs)
        encoded = repr([r.__dict__ for r in logs])
        assert cred["player_token"] not in encoded and "rejected-secret" not in encoded
        assert "token=" not in encoded
    with caplog.at_level(logging.INFO, logger="xcard.test.access"):
        asyncio.run(scenario())


def test_never_started_app_cleanup_opens_no_sqlite_connection(tmp_path):
    async def scenario():
        app = create_app(db_path=tmp_path / "never.db")
        db = app[api.DB]
        assert db._connection is None
        await app.cleanup()
        await app.cleanup()
        assert db._connection is None and not (tmp_path / "never.db").exists()
    asyncio.run(scenario())


def test_failed_startup_closes_sqlite(tmp_path):
    async def scenario():
        presets = tmp_path / "presets"
        presets.mkdir()
        (presets / "invalid.json").write_text("{}", encoding="utf-8")
        app = create_app(db_path=tmp_path / "startup.db", presets_dir=presets)
        server = TestServer(app)
        try:
            with pytest.raises(ValueError):
                await server.start_server()
            assert app[api.DB]._closed
            with pytest.raises(sqlite3.ProgrammingError):
                app[api.DB]._connection.execute("SELECT 1")
        finally:
            await server.close()
    asyncio.run(scenario())


def test_shutdown_closes_ws_but_db_survives_inflight_upload(tmp_path):
    async def scenario():
        app = create_app(db_path=tmp_path / "lifecycle.db", uploads_dir=tmp_path / "uploads")
        client = TestClient(TestServer(app))
        await client.start_server()
        db = app[api.DB]
        assert db._connection is not None
        pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Lifecycle"})
        cred = await rest(client, "POST", "/api/v1/rooms", 201, json={"nickname": "Host"})
        ws = await connect(client, cred)
        await receive(ws, "room_state")
        started, resume = asyncio.Event(), asyncio.Event()
        raw = (b'--b\r\nContent-Disposition: form-data; name="file"; filename="x.png"\r\n\r\n'
               + image_bytes() + b"\r\n--b--\r\n")

        async def chunks():
            yield raw[:80]
            started.set()
            await resume.wait()
            yield raw[80:]

        request = asyncio.create_task(rest(client, "POST", f"/api/v1/card-faces/{pack['id']}/faces/A",
                                           data=chunks(), headers={"Content-Type": "multipart/form-data; boundary=b"}))
        try:
            await started.wait()
            await asyncio.wait_for(app.shutdown(), 1)
            assert not app[api.ROOMS].rooms[cred["room_code"]].sockets
            assert not db._closed
            assert db.get_card_face_pack(pack["id"])["name"] == "Lifecycle"
            resume.set()
            uploaded = await asyncio.wait_for(request, 2)
            assert "A" in uploaded["faces"]
        finally:
            resume.set()
            await request
            await client.close()
        assert db._closed
        with pytest.raises(sqlite3.ProgrammingError):
            db._connection.execute("SELECT 1")
        await app.cleanup()
    asyncio.run(scenario())


@pytest.mark.parametrize("host,expected", [
    ("0.0.0.0", ["localhost", "192.168.1.10"]), ("::", ["localhost", "192.168.1.10"]),
    ("", ["localhost", "192.168.1.10"]), ("127.0.0.1", ["127.0.0.1"]),
    ("::1", ["[::1]"]), ("localhost", ["localhost"]),
    ("192.168.1.30", ["192.168.1.30"]), ("2001:db8::30", ["[2001:db8::30]"]),
])
def test_advertised_urls_match_bind_host_and_banner(tmp_path, monkeypatch, capsys, host, expected):
    class Probe:
        def __enter__(self):
            return self

        def __exit__(self, *args):
            pass

        def connect(self, target):
            pass

        def getsockname(self):
            return ("192.168.1.10", 0)

    import xcard.__main__ as launcher
    from xcard.server import network
    # Keep discovery deterministic when ipconfig contributes additional NICs.
    monkeypatch.setattr(network, "discover_interfaces", lambda: [("192.168.1.10", "Ethernet")])
    loop = asyncio.new_event_loop()
    monkeypatch.setattr(api.socket, "socket", lambda *args: Probe())
    monkeypatch.setattr(api.socket, "getaddrinfo", lambda *args: [])
    urls = [f"http://{address}:9123" for address in expected]
    assert api.server_urls(9123, host) == urls
    # Invoke server-info without replacing real networking sockets.
    class Request:
        app = {api.HOST: host, api.PORT: 9123}
    try:
        assert json.loads(loop.run_until_complete(api.server_info(Request())).text)["urls"] == urls
    finally:
        loop.close()
    monkeypatch.setattr("sys.argv", ["xcard", "--host", host, "--port", "9123"])
    sentinel = object()
    monkeypatch.setattr(launcher, "create_app", lambda **kwargs: sentinel)
    calls = []
    monkeypatch.setattr(launcher.web, "run_app", lambda app, **kwargs: calls.append((app, kwargs)))
    launcher.main()
    assert [line.strip() for line in capsys.readouterr().out.splitlines() if line.strip().startswith("http")] == urls
    assert calls[0][1]["access_log_class"] is SafeAccessLogger


@pytest.mark.parametrize("path", ["/api/v1/community/rules", "/api/v1/card-faces", "/api/v1/rooms"])
def test_missing_required_fields_are_invalid_request(tmp_path, path):
    async def scenario():
        async with client_for(tmp_path) as client:
            assert (await rest(client, "POST", path, 400, json={}))["code"] == "invalid_request"
            room = await rest(client, "POST", "/api/v1/rooms", 201, json={"nickname": "Host"})
            assert (await rest(client, "POST", f"/api/v1/rooms/{room['room_code']}/join", 400, json={}))["code"] == "invalid_request"
            assert (await rest(client, "GET", "/api/v1/community/rules/missing", 404))["code"] == "not_found"
    asyncio.run(scenario())
