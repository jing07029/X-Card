"""Real HTTP/WS integration coverage without an async pytest plugin."""

import asyncio
from contextlib import asynccontextmanager
from io import BytesIO
import json
from pathlib import Path
import random

from aiohttp import FormData, WSMsgType, WSServerHandshakeError
from aiohttp.test_utils import TestClient, TestServer
from PIL import Image
import pytest
from yarl import URL

from xcard.config import MAX_UPLOAD_SIZE, STARRY_CATGIRL_DECK_DIR
from xcard.models.cards import CARD_KINDS
from xcard.server import api
from xcard.server.app import create_app


@asynccontextmanager
async def client_for(tmp_path, **kwargs):
    app = create_app(db_path=tmp_path / "test.db", uploads_dir=tmp_path / "uploads", **kwargs)
    async with TestClient(TestServer(app)) as client:
        yield client


async def rest(client, method, path, status=200, **kwargs):
    async with client.request(method, path, **kwargs) as response:
        data = await response.json()
        assert response.status == status, data
        assert response.headers["Access-Control-Allow-Origin"] == "*"
        return data


async def receive(ws, kind):
    while True:
        msg = await ws.receive(timeout=5)
        assert msg.type == WSMsgType.TEXT, msg
        data = json.loads(msg.data)
        assert data.get("type") != "error" or kind == "error", data
        if data["type"] == kind:
            return data


async def state(ws, predicate=lambda s: True):
    while True:
        snapshot = (await receive(ws, "room_state"))["state"]
        if predicate(snapshot):
            return snapshot


def player(snapshot, player_id):
    return next(p for p in snapshot["players"] if p["player_id"] == player_id)


def assert_private(snapshot, viewer, credentials):
    encoded = json.dumps(snapshot)
    assert "player_token" not in encoded
    for cred in credentials:
        assert cred["player_token"] not in encoded
    if snapshot["phase"] != "finished":
        for p in snapshot["players"]:
            assert ("hand" in p) == (p["player_id"] == viewer or p["hand_revealed"])


async def connect(client, cred):
    return await client.ws_connect(f"/ws/rooms/{cred['room_code']}",
                                   params={"player_id": cred["player_id"], "token": cred["player_token"]})


async def table(client, rule_id="doudizhu", count=3, code=None):
    data = {"nickname": "  Host  ", "rule_id": rule_id}
    if code:
        data["room_code"] = code
    creds = [await rest(client, "POST", "/api/v1/rooms", 201, json=data)]
    code = creds[0]["room_code"]
    for i in range(1, count):
        creds.append(await rest(client, "POST", f"/api/v1/rooms/{code}/join", json={"nickname": f"P{i}"}))
    sockets = [await connect(client, c) for c in creds]
    for ws in sockets:
        await state(ws, lambda s: all(p["connected"] for p in s["players"]))
    return code, creds, sockets


async def action(sockets, index, kind, **data):
    await sockets[index].send_json({"type": kind, **data})
    return [await state(ws) for ws in sockets]


async def ready_start(sockets):
    for index in range(1, len(sockets)):
        await action(sockets, index, "set_ready", ready=True)
    return await action(sockets, 0, "start_game")


def image_bytes(fmt="PNG"):
    with Image.new("RGB", (32, 48), "red") as image:
        output = BytesIO()
        image.save(output, format=fmt)
        return output.getvalue()


async def upload(client, pack_id, raw, status=200):
    body = FormData()
    body.add_field("file", BytesIO(raw), filename="face.png", content_type="image/png")
    return await rest(client, "POST", f"/api/v1/card-faces/{pack_id}/faces/A", status, data=body)


def test_starry_official_pack(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            pid = "gemini_starry_catgirl"
            path = f"/api/v1/card-faces/{pid}"
            pack = await rest(client, "GET", path)
            assert pack in (await rest(client, "GET", "/api/v1/card-faces"))["items"]
            assert pack["name"] == "Gemini 星空猫娘" and pack["id"] == pid
            assert pack["is_builtin"] and pack["author"] == "Official"
            assert len(pack["faces"]) == 15
            for kind in CARD_KINDS:
                url = f"/assets/{pid}/{kind}.webp"
                assert pack["faces"][kind] == url
                async with client.get(url) as response:
                    assert response.status == 200
                    raw = await response.read()
                assert raw == (STARRY_CATGIRL_DECK_DIR / f"{kind}.webp").read_bytes()
                with Image.open(BytesIO(raw)) as image:
                    assert image.format == "WEBP"
                    image.load()

            await upload(client, pid, image_bytes(), 400)
            await rest(client, "DELETE", path + "/faces/A", 400)
            await rest(client, "DELETE", path, 400)
            profile = await rest(client, "POST", "/api/v1/profiles", 201,
                                 json={"nickname": "Cat", "favorite_pack_id": pid})
            assert profile["profile"]["favorite_pack_id"] == pid

            host = await rest(client, "POST", "/api/v1/rooms", 201, json={
                "nickname": "Host", "rule_id": "doudizhu", "card_face_pack_id": pid})
            guest = await rest(client, "POST", f"/api/v1/rooms/{host['room_code']}/join",
                               json={"nickname": "Cat", "card_face_pack_id": pid})
            ws = await connect(client, host)
            snapshot = await state(ws)
            for cred in (host, guest):
                seat = player(snapshot, cred["player_id"])
                assert seat["card_face_pack_id"] == pid
                assert seat["card_face_faces"] == pack["faces"]
                assert seat["card_face_pack_name"] == pack["name"]
            for key in ("base", pid):
                snapshot, = await action([ws], 0, "set_card_face_pack", pack_id=key)
                assert player(snapshot, host["player_id"])["card_face_pack_id"] == key
            await ws.close()

    asyncio.run(scenario())


def test_health_metadata_static_cors_errors(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            assert (await rest(client, "GET", "/api/v1/health"))["status"] == "ok"
            info = await rest(client, "GET", "/api/v1/server-info")
            assert info["host"] == "0.0.0.0" and info["port"] == 8000
            assert info["urls"][0] == "http://localhost:8000"
            assert len(info["urls"]) == len(set(info["urls"]))
            kinds = await rest(client, "GET", "/api/v1/cards/kinds")
            assert len(kinds["kinds"]) == 15
            assert sum(k["is_joker"] for k in kinds["kinds"]) == 2
            for kind in kinds["kinds"]:
                assert kind["label"] and kind["zh_label"]
                async with client.get(kind["base_url"]) as response:
                    assert response.status == 200
            async with client.options("/api/v1/rooms", headers={"Origin": "http://mobile.test",
                                                               "Access-Control-Request-Method": "POST"}) as response:
                assert response.status == 204
                assert response.headers["Access-Control-Allow-Origin"] == "*"
                assert "POST" in response.headers["Access-Control-Allow-Methods"]
            await rest(client, "GET", "/missing", 404)
            await rest(client, "POST", "/api/v1/rooms", 400, data="{")
            await rest(client, "POST", "/api/v1/rooms", 400, json=[])
            await rest(client, "POST", "/api/v1/rooms", 413, data=BytesIO(b"x" * (6 * 1024 * 1024 + 1)))
            async with client.get("/") as response:
                assert response.status == 200 and 'src="/js/main.js"' in await response.text()
        # The app also supports a frontend directory that does not exist yet.
        async with client_for(tmp_path, static_dir=tmp_path / "absent") as client:
            async with client.get("/") as response:
                assert response.status == 200
    asyncio.run(scenario())


def test_frontend_static_modules(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            paths = ["/", "/manifest.json", "/css/styles.css", "/css/atelier.css", "/css/table.css", *[
                f"/js/{name}.js" for name in (
                    "main", "api", "card-renderer", "table-view", "table-motion", "card-studio",
                    "rule-editor", "community-view", "pattern-matcher", "profile-view")]]
            for path in paths:
                async with client.get(path) as response:
                    assert response.status == 200, path
                    assert await response.read(), path
                    if path == "/manifest.json":
                        manifest = await response.json()
                        assert manifest["start_url"] == "/"
                        assert manifest["display"] == "standalone"
    asyncio.run(scenario())


def test_card_face_lifecycle(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            assert (await rest(client, "GET", "/api/v1/card-faces"))["items"][0]["id"] == "base"
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Art", "author": "Me"})
            pid = pack["id"]
            assert (await rest(client, "GET", f"/api/v1/card-faces/{pid}"))["name"] == "Art"
            code, creds, sockets = await table(client, "free_sandbox", 2)
            await action(sockets, 0, "set_card_face_pack", pack_id=pid)
            for fmt in ("PNG", "JPEG"):
                old = pack["faces"].get("A")
                pack = await upload(client, pid, image_bytes(fmt))
                url = pack["faces"]["A"]
                async with client.get(url) as response:
                    assert response.status == 200
                    assert response.headers["Cache-Control"].endswith("immutable")
                    with Image.open(BytesIO(await response.read())) as image:
                        assert image.format == "WEBP"
                        image.verify()
                for ws in sockets:
                    snapshot = await state(ws)
                    assert player(snapshot, creds[0]["player_id"])["card_face_faces"]["A"] == url
                if old:
                    assert not (tmp_path / "uploads/card_faces" / pid / Path(old).name).exists()
                    await rest(client, "GET", old, 404)
            assert (await upload(client, pid, b"x" * (MAX_UPLOAD_SIZE + 1), 413))["code"] == "file_too_large"
            await upload(client, pid, b"corrupt", 400)
            # Include chunked input to exercise the streaming bound without Content-Length.
            async def huge_chunks():
                for _ in range(81):
                    yield b"x" * (64 * 1024)
            body = FormData()
            body.add_field("file", huge_chunks(), filename="large.png", content_type="image/png")
            await rest(client, "POST", f"/api/v1/card-faces/{pid}/faces/A", 413, data=body)
            for path in ("/uploads/card_faces/%2e%2e/A.webp", f"/uploads/card_faces/{pid}/%2e%2e%2fsecret.webp",
                         f"/uploads/card_faces/{pid}/A.png", "/uploads/card_faces/bad.pack/A.webp"):
                await rest(client, "GET", URL(path, encoded=True), 404)
            pack = await rest(client, "DELETE", f"/api/v1/card-faces/{pid}/faces/A")
            assert "A" not in pack["faces"]
            for ws in sockets:
                assert not player(await state(ws), creds[0]["player_id"])["card_face_faces"]
            await upload(client, pid, image_bytes())
            for ws in sockets:
                await state(ws)
            assert await rest(client, "DELETE", f"/api/v1/card-faces/{pid}") == {"deleted": pid}
            assert not (tmp_path / "uploads/card_faces" / pid).exists()
            for ws in sockets:
                assert player(await state(ws), creds[0]["player_id"])["card_face_pack_id"] == "base"
            await rest(client, "GET", f"/api/v1/card-faces/{pid}", 404)
            await rest(client, "DELETE", "/api/v1/card-faces/base", 400)
            await rest(client, "POST", "/api/v1/card-faces/base/faces/A", 400, json={})
    asyncio.run(scenario())


def test_rule_community_lifecycle(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            entries = await rest(client, "GET", "/api/v1/community/rules")
            assert entries["total"] == 3 and all(r["is_official"] for r in entries["items"])
            rule = (await rest(client, "GET", "/api/v1/community/rules/free_sandbox"))["rule_definition"]
            assert (await rest(client, "POST", "/api/v1/rules/validate", json=rule))["valid"]
            bad = await rest(client, "POST", "/api/v1/rules/validate", 400, json={"name": "bad"})
            assert bad["errors"]
            invalid = {**rule, "min_players": 4, "max_players": 2}
            assert (await rest(client, "POST", "/api/v1/rules/validate", 400, json=invalid))["errors"]
            published = await rest(client, "POST", "/api/v1/community/rules", 201,
                                   json={"rule_definition": rule, "name": "Party 100%", "author": "Tester",
                                         "description": "Friends", "tags": ["party"]})
            rid = published["id"]
            assert not published["is_official"]
            entries = await rest(client, "GET", "/api/v1/community/rules", params={
                "q": "100%", "dealing_mode": "manual_draw", "judging_mode": "manual_judge",
                "players": "4", "tag": "party", "sort": "newest"})
            assert [r["id"] for r in entries["items"]] == [rid]
            assert (await rest(client, "GET", "/api/v1/community/rules", params={"q": "missing"}))["total"] == 0
            assert await rest(client, "POST", f"/api/v1/community/rules/{rid}/like") == {"id": rid, "likes": 1}
            for count in (1, 2):
                downloaded = await rest(client, "POST", f"/api/v1/community/rules/{rid}/download")
                assert downloaded["id"] == rid
                assert (await rest(client, "POST", "/api/v1/rules/validate", json=downloaded))["valid"]
                assert (await rest(client, "GET", f"/api/v1/community/rules/{rid}"))["downloads"] == count
            for sort in ("popular", "downloads"):
                assert (await rest(client, "GET", "/api/v1/community/rules", params={"sort": sort}))["items"][0]["id"] == rid
            await rest(client, "GET", "/api/v1/community/rules", 400, params={"sort": "bad"})
            await rest(client, "GET", "/api/v1/community/rules", 400, params={"players": "no"})
            await rest(client, "GET", "/api/v1/community/rules/missing", 404)
            created = await rest(client, "POST", "/api/v1/rooms", 201,
                                 json={"nickname": "N", "rule_definition": rule})
            assert created["room"]["rule_name"] == rule["name"]
    asyncio.run(scenario())


def test_doudizhu_full_game_and_reconnection(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            code, creds, sockets = await table(client, code=" ddz1 ")
            assert code == "DDZ1"
            room = client.app[api.ROOMS].rooms[code]
            room.engine.rng = random.Random(22)
            await rest(client, "POST", f"/api/v1/rooms/{code}/join", 409, json={"nickname": "Fourth"})
            public = await rest(client, "GET", f"/api/v1/rooms/{code}")
            assert "players" not in public and "player_token" not in json.dumps(public)
            assert (await rest(client, "GET", "/api/v1/rooms"))["items"][0] == public
            snapshots = await ready_start(sockets)
            for i, snapshot in enumerate(snapshots):
                assert snapshot["phase"] == "bidding"
                assert len(player(snapshot, creds[i]["player_id"])["hand"]) == 17
                assert_private(snapshot, creds[i]["player_id"], creds)
            landlord = next(i for i, c in enumerate(creds) if c["player_id"] == snapshots[0]["current_turn_player_id"])
            snapshots = await action(sockets, landlord, "bid", score=3)
            assert snapshots[0]["phase"] == "playing"
            assert len(snapshots[0]["bottom_cards"]) == 3
            assert player(snapshots[0], creds[landlord]["player_id"])["hand_count"] == 20
            for i, snapshot in enumerate(snapshots):
                assert_private(snapshot, creds[i]["player_id"], creds)
            # Disconnect, observe public status, rejoin with credentials in active play.
            reconnect = (landlord + 1) % 3
            original = player(snapshots[reconnect], creds[reconnect]["player_id"])["hand"]
            await sockets[reconnect].close()
            for i, ws in enumerate(sockets):
                if i != reconnect:
                    await state(ws, lambda s: not player(s, creds[reconnect]["player_id"])["connected"])
            restored = await rest(client, "POST", f"/api/v1/rooms/{code}/join", json={
                "nickname": "ignored", "player_id": creds[reconnect]["player_id"],
                "player_token": creds[reconnect]["player_token"]})
            assert player(restored["room"], creds[reconnect]["player_id"])["hand"] == original
            for i, ws in enumerate(sockets):
                if i != reconnect:
                    await state(ws)
            sockets[reconnect] = await connect(client, creds[reconnect])
            snapshots = [await state(ws) for ws in sockets]
            # The leader plays a hint; both other players pass and the trick resets.
            await sockets[landlord].send_json({"type": "request_hint"})
            hint = (await receive(sockets[landlord], "hint"))["card_ids"]
            assert hint
            snapshots = await action(sockets, landlord, "play_cards", card_ids=hint)
            for _ in range(2):
                turn = snapshots[0]["current_turn_player_id"]
                index = next(i for i, c in enumerate(creds) if c["player_id"] == turn)
                snapshots = await action(sockets, index, "pass_turn")
            assert snapshots[0]["current_trick_play"] is None
            assert snapshots[0]["current_turn_player_id"] == creds[landlord]["player_id"]
            # Play the entire round through the public WS protocol.
            for _ in range(500):
                if snapshots[0]["phase"] == "finished":
                    break
                turn = snapshots[0]["current_turn_player_id"]
                index = next(i for i, c in enumerate(creds) if c["player_id"] == turn)
                await sockets[index].send_json({"type": "request_hint"})
                cards = (await receive(sockets[index], "hint"))["card_ids"]
                snapshots = await action(sockets, index, "play_cards", card_ids=cards) if cards else await action(sockets, index, "pass_turn")
                for i, snapshot in enumerate(snapshots):
                    assert_private(snapshot, creds[i]["player_id"], creds)
            assert snapshots[0]["phase"] == "finished" and snapshots[0]["winners"]
            for snapshot in snapshots:
                assert all("hand" in p for p in snapshot["players"])
            snapshots = await action(sockets, 0, "restart_game", mode="rematch")
            assert snapshots[0]["phase"] == "bidding"
            assert all(p["hand_count"] == 17 for p in snapshots[0]["players"])
            snapshots = await action(sockets, 0, "restart_game", mode="lobby")
            assert snapshots[0]["phase"] == "lobby"
            assert all(p["hand_count"] == 0 for p in snapshots[0]["players"])
            assert all(not p["ready"] for p in snapshots[0]["players"][1:])
    asyncio.run(scenario())


def test_four_player_manual_vote_e2e(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "My faces"})
            pack = await upload(client, pack["id"], image_bytes())
            code, creds, sockets = await table(client, "free_sandbox", 4)
            await rest(client, "POST", f"/api/v1/rooms/{code}/join", 409, json={"nickname": "Fifth"})
            snapshots = await action(sockets, 1, "set_card_face_pack", pack_id=pack["id"])
            assert all(player(s, creds[1]["player_id"])["card_face_faces"] == pack["faces"] for s in snapshots)
            await ready_start(sockets)
            snapshots = await action(sockets, 0, "deal_round")
            assert all(p["hand_count"] == 1 for p in snapshots[0]["players"])
            snapshots = await action(sockets, 2, "draw_card", count=2)
            assert player(snapshots[2], creds[2]["player_id"])["hand_count"] == 3
            held = player(snapshots[2], creds[2]["player_id"])["hand"]
            snapshots = await action(sockets, 2, "play_cards", card_ids=[held[0]["id"], held[1]["id"]])
            assert len(snapshots[0]["table_plays"][0]["cards"]) == 2
            snapshots = await action(sockets, 2, "toggle_reveal_hand", revealed=True)
            assert all(len(player(s, creds[2]["player_id"])["hand"]) == 1 for s in snapshots)
            snapshots = await action(sockets, 3, "clear_table")
            assert not snapshots[0]["table_plays"] and snapshots[0]["discard_pile_count"] == 2
            # Target self-proposes, so all three others must vote.
            snapshots = await action(sockets, 3, "propose_vote", target_player_id=creds[3]["player_id"], verdict="eliminate")
            vote_id = snapshots[0]["active_vote"]["id"]
            await action(sockets, 0, "cast_vote", vote_id=vote_id, decision="agree")
            snapshots = await action(sockets, 1, "cast_vote", vote_id=vote_id, decision="disagree")
            assert snapshots[0]["active_vote"] is None
            assert not player(snapshots[0], creds[3]["player_id"])["eliminated"]
            snapshots = await action(sockets, 3, "propose_vote", target_player_id=creds[3]["player_id"], verdict="eliminate")
            vote_id = snapshots[0]["active_vote"]["id"]
            for i in range(3):
                snapshots = await action(sockets, i, "cast_vote", vote_id=vote_id, decision="agree")
            assert player(snapshots[0], creds[3]["player_id"])["eliminated"]
            held = player(snapshots[3], creds[3]["player_id"])["hand"]
            for payload in ({"type": "draw_card"}, {"type": "play_cards", "card_ids": [held[0]["id"]]}):
                await sockets[3].send_json(payload)
                assert "Eliminated" in (await receive(sockets[3], "error"))["message"]
            snapshots = await action(sockets, 1, "propose_vote", target_player_id=creds[1]["player_id"], verdict="win")
            vote_id = snapshots[0]["active_vote"]["id"]
            for i in (0, 2, 3):
                snapshots = await action(sockets, i, "cast_vote", vote_id=vote_id, decision="agree")
            assert snapshots[0]["phase"] == "finished"
            assert snapshots[0]["winners"] == [creds[1]["player_id"]]
            for index, snapshot in enumerate(snapshots):
                for seat in snapshot["players"]:
                    assert ("hand" in seat) == (
                        seat["player_id"] == creds[index]["player_id"] or seat["hand_revealed"])
    asyncio.run(scenario())


def test_host_leave_chat_and_errors(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            code, creds, sockets = await table(client, "free_sandbox", 2)
            await sockets[0].send_json({"type": "chat", "text": "  hello  "})
            for ws in sockets:
                assert (await receive(ws, "chat_message"))["message"]["text"] == "hello"
            # A ping barrier proves no error was delivered to the other socket.
            for payload in ({"type": "start_game"}, {"type": "set_ready", "ready": "yes"},
                            {"type": "play_cards", "card_ids": [{}]}, {"type": "chat", "text": " "},
                            {"type": "set_card_face_pack", "pack_id": "missing"}, {"type": "unknown"}):
                await sockets[1].send_json(payload)
                await receive(sockets[1], "error")
                await sockets[0].send_json({"type": "ping"})
                assert (await receive(sockets[0], "pong"))["type"] == "pong"
            await sockets[1].send_str("{")
            await receive(sockets[1], "error")
            await sockets[1].send_json({"type": "ping"})
            await receive(sockets[1], "pong")
            await sockets[0].send_json({"type": "leave_room"})
            snapshot = await state(sockets[1], lambda s: len(s["players"]) == 1)
            assert snapshot["host_player_id"] == creds[1]["player_id"]
            assert snapshot["players"][0]["seat_index"] == 0
            assert snapshot["chat_history"][0]["text"] == "hello"
            await sockets[1].send_json({"type": "leave_room"})
            await sockets[1].receive(timeout=5)
            await rest(client, "GET", f"/api/v1/rooms/{code}", 404)
            assert not (await rest(client, "GET", "/api/v1/rooms"))["items"]
    asyncio.run(scenario())


def test_room_validation_rule_update_socket_replacement_and_active_leave(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            for data in ({"nickname": " "}, {"nickname": "x" * 25}, {"nickname": "N", "room_code": "../bad"},
                         {"nickname": "N", "card_face_pack_id": "missing"}, {"nickname": "N", "rule_definition": {}}):
                response = await client.post("/api/v1/rooms", json=data)
                assert response.status in (400, 404)
                await response.read()
            code, creds, sockets = await table(client, "free_sandbox", 4)
            await rest(client, "POST", "/api/v1/rooms", 409, json={"nickname": "N", "room_code": code.lower()})
            await rest(client, "POST", f"/api/v1/rooms/{code}/join", 403, json={
                "nickname": "N", "player_id": creds[0]["player_id"], "player_token": "wrong"})
            with pytest.raises(WSServerHandshakeError) as error:
                await client.ws_connect(f"/ws/rooms/{code}", params={"player_id": creds[0]["player_id"], "token": "wrong"})
            assert error.value.status == 403
            await sockets[0].send_json({"type": "update_rule", "rule_id": "doudizhu"})
            await receive(sockets[0], "error")  # Four seats cannot fit Dou Dizhu.
            await action(sockets, 1, "set_ready", ready=True)
            snapshots = await action(sockets, 0, "update_rule", rule_id="run_fast")
            assert snapshots[0]["rule_id"] == "run_fast" and not snapshots[0]["players"][1]["ready"]
            await action(sockets, 0, "update_rule", rule_id="free_sandbox")
            # Replacement WS survives the stale socket's eventual detach.
            replacement = await connect(client, creds[1])
            closed = await sockets[1].receive(timeout=5)
            while closed.type == WSMsgType.TEXT:
                closed = await sockets[1].receive(timeout=5)
            assert (closed.data, closed.extra) == (4409, "replaced")
            sockets[1] = replacement
            for ws in sockets:
                await state(ws)
            await ready_start(sockets)
            dealt = await action(sockets, 0, "deal_round")
            assert dealt[0]["match_id"] and len({s["match_id"] for s in dealt}) == 1
            for _ in range(2):
                await rest(client, "POST", f"/api/v1/rooms/{code}/leave", json={
                    key: creds[0][key] for key in ("player_id", "player_token")})
            for ws in sockets[1:]:
                snapshot = await state(ws, lambda s: not s["players"][0]["connected"])
                assert len(snapshot["players"]) == 4 and snapshot["players"][0]["hand_count"] == 1
                assert snapshot["host_player_id"] == creds[1]["player_id"]
                assert (await receive(ws, "event"))["event"]["kind"] == "player_left"
            # The departed player may reclaim the preserved hand.
            restored = await rest(client, "POST", f"/api/v1/rooms/{code}/join", json={
                "nickname": "N", "player_id": creds[0]["player_id"], "player_token": creds[0]["player_token"]})
            assert player(restored["room"], creds[0]["player_id"])["hand_count"] == 1
            for ws in sockets[1:]:
                await state(ws)
            sockets[0] = await connect(client, creds[0])
            for ws in sockets:
                await state(ws)
            # Explicitly leaving every active seat cleans up the room.
            for i, ws in enumerate(sockets):
                await ws.send_json({"type": "leave_room"})
                for remaining in sockets[i + 1:]:
                    await state(remaining, lambda s, i=i: not s["players"][i]["connected"])
            await rest(client, "GET", f"/api/v1/rooms/{code}", 404)
    asyncio.run(scenario())


def test_rest_leave_auth_host_and_idempotency(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            code, creds, sockets = await table(client, "free_sandbox", 2)
            path = f"/api/v1/rooms/{code}/leave"
            host, peer = [{k: seat[k] for k in ("player_id", "player_token")} for seat in creds]
            await rest(client, "POST", path, 403, json={**host, "player_token": "bad"})
            await rest(client, "POST", path, 400, json={})
            assert await rest(client, "POST", path, json=host) == {"left": True}
            snapshot = await state(sockets[1], lambda s: len(s["players"]) == 1)
            assert snapshot["host_player_id"] == peer["player_id"]
            assert snapshot["match_id"] is None
            for body in (host, peer, peer):
                assert await rest(client, "POST", path, json=body) == {"left": True}
            await rest(client, "GET", f"/api/v1/rooms/{code}", 404)
    asyncio.run(scenario())
