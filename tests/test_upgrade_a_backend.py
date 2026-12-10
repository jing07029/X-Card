"""Milestone A: pure policy tests, persisted profiles and real HTTP/WS timers."""

import asyncio
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from copy import deepcopy
from io import BytesIO
import json
import sqlite3
from unittest.mock import patch

from aiohttp import FormData
from PIL import Image
from pydantic import ValidationError
import pytest
from yarl import URL

from conftest import cards, load_rule, make_engine
from test_server_integration import (action, client_for, connect, image_bytes, player,
                                     ready_start, receive, rest, state, table)
from xcard.config import MAX_UPLOAD_SIZE
from xcard.engine.patterns import find_playable_hint
from xcard.models.rules import RuleDefinition, TimingConfig
from xcard.server import api, network, tunnel
from xcard.server.rooms import RoomManager
from xcard.storage.database import Database
from xcard.storage.media import save_profile_avatar, remove_profile_avatar


@pytest.mark.parametrize("name,enabled,seconds,action_name", [
    ("doudizhu", True, 25, "auto_pass_or_play"),
    ("run_fast", True, 20, "auto_pass_or_play"),
    ("free_sandbox", False, 60, "notify_only"),
])
def test_preset_timing(name, enabled, seconds, action_name):
    timing = load_rule(name).timing
    assert timing.model_dump() == dict(enabled=enabled, turn_seconds=seconds,
                                       bid_seconds=15, timeout_action=action_name, locked=True)


@pytest.mark.parametrize("field,value", [("turn_seconds", 4), ("turn_seconds", 301),
                                         ("bid_seconds", 4), ("bid_seconds", 121),
                                         ("timeout_action", "discard")])
def test_timing_validation(field, value):
    with pytest.raises(ValidationError):
        TimingConfig(**{field: value})


def test_custom_rules_default_to_no_timer():
    data = load_rule("run_fast").model_dump()
    del data["timing"]
    rule = RuleDefinition.model_validate(data)
    assert rule.timing == TimingConfig()
    assert not rule.timing.enabled
    assert TimingConfig(turn_seconds=5, bid_seconds=5)
    assert TimingConfig(turn_seconds=300, bid_seconds=120)


def test_engine_timeout_bidding_and_stale_player():
    engine = make_engine()
    current = engine.state.current_turn_player_id
    original = deepcopy(engine.state)
    assert engine.handle_timeout("someone_else") is None
    assert engine.state == original
    assert engine.handle_timeout(current) == {"kind": "auto_bid", "player_id": current, "score": 0}
    assert engine.state.bidding_state.bids[current] == 0
    assert engine.state.current_turn_player_id != current


def test_engine_timeout_smallest_lead_and_following_pass():
    engine = make_engine("run_fast", 2)
    first = engine.state.current_turn_player_id
    hand = engine._player(first).hand
    expected = find_playable_hint(hand, None, engine.rule)
    assert len(expected) == 1
    lowest = min(engine.rule.rank_order.index(c.kind) for c in hand)
    assert engine.rule.rank_order.index(next(c for c in hand if c.id == expected[0]).kind) == lowest
    result = engine.handle_timeout(first)
    assert result == {"kind": "auto_play", "player_id": first, "card_ids": expected}
    second = engine.state.current_turn_player_id
    assert engine.handle_timeout(second) == {"kind": "auto_pass", "player_id": second}
    assert engine.state.current_trick_play is None
    assert engine.state.current_turn_player_id == first


@pytest.mark.parametrize("action_name", ["auto_pass", "notify_only"])
def test_engine_timeout_notice_preserves_mandatory_lead(action_name):
    engine = make_engine("run_fast", 2, timing={"timeout_action": action_name})
    before = deepcopy(engine.state)
    current = engine.state.current_turn_player_id
    assert engine.handle_timeout() == {"kind": "timeout_notice", "player_id": current}
    assert engine.state.action_log[-1] == {"action": "timeout_notice", "player_id": current}
    before.action_log = engine.state.action_log
    assert engine.state == before


@pytest.mark.parametrize("manual,allow_leading", [(False, True), (True, False)])
def test_engine_timeout_pass_when_allowed(manual, allow_leading):
    name = "free_sandbox" if manual else "run_fast"
    engine = make_engine(name, 2, timing={"enabled": True, "timeout_action": "auto_pass"},
                         judging={"turn_enforced": True, "allow_pass_when_leading": allow_leading})
    current = engine.state.current_turn_player_id
    assert engine.handle_timeout() == {"kind": "auto_pass", "player_id": current}
    assert engine.state.current_turn_player_id != current


@pytest.mark.parametrize("guard", ["disabled", "manual_free", "lobby", "finished"])
def test_engine_timeout_guards(guard):
    engine = make_engine("free_sandbox" if guard == "manual_free" else "run_fast", 2)
    if guard == "disabled":
        engine.rule.timing.enabled = False
    elif guard == "manual_free":
        engine.rule.timing.enabled = True
    else:
        engine.state.phase = guard
    original = deepcopy(engine.state)
    assert engine.handle_timeout() is None
    assert engine.state == original


def test_engine_timeout_fallback_and_unplayable_custom_rule(monkeypatch):
    engine = make_engine("run_fast", 2)
    monkeypatch.setattr("xcard.engine.game_engine.find_playable_hint", lambda *args: None)
    expected = engine._player("0").hand[-1].id
    assert engine.handle_timeout()["card_ids"] == [expected]
    engine = make_engine("run_fast", 2, judging={"allowed_patterns": ["pair"]})
    engine._player("0").hand = cards("3")
    assert engine.handle_timeout()["kind"] == "timeout_notice"
    assert engine._player("0").hand == cards("3")


def test_server_real_timeout_websocket_cancellation_and_stats(tmp_path):
    async def scenario():
        async with client_for(tmp_path, timer_scale=0.02) as client:
            profiles = [await rest(client, "POST", "/api/v1/profiles", 201,
                                   json={"nickname": name}) for name in ("Host", "Guest")]
            rule = load_rule("run_fast", dealing={"initial_hand_size": 2},
                             timing={"turn_seconds": 5}).model_dump()
            host = await rest(client, "POST", "/api/v1/rooms", 201,
                              json={"nickname": "Host", "rule_definition": rule,
                                    "profile_id": profiles[0]["profile"]["id"],
                                    "profile_token": profiles[0]["profile_token"]})
            code = host["room_code"]
            guest = await rest(client, "POST", f"/api/v1/rooms/{code}/join",
                               json={"nickname": "Guest", "profile_id": profiles[1]["profile"]["id"],
                                     "profile_token": profiles[1]["profile_token"]})
            sockets = [await connect(client, credentials) for credentials in (host, guest)]
            for ws in sockets:
                await state(ws, lambda s: all(p["connected"] for p in s["players"]))
            snapshots = await ready_start(sockets)
            snapshot = snapshots[0]
            assert snapshot["turn_duration_seconds"] == 5
            assert 0 < snapshot["turn_deadline_at"] - snapshot["server_now"] <= 0.1
            manager = client.app[api.ROOMS]
            room = manager.rooms[code]
            original_task, token = room.turn_timer_task, room.turn_timer_token
            card_id = player(snapshot, host["player_id"])["hand"][-1]["id"]
            await action(sockets, 0, "play_cards", card_ids=[card_id])
            assert original_task.cancelled()
            assert room.turn_timer_token > token
            assert room.turn_timer_task is not original_task
            # The second player's timeout automatically passes, then the leader
            # automatically plays their last card and finishes the match.
            for ws in sockets:
                passed = await state(ws, lambda s: any(log["action"] == "pass" for log in s["action_log"]))
                assert passed["current_turn_player_id"] == host["player_id"]
                event = (await receive(ws, "event"))["event"]
                assert event["kind"] == "auto_pass" and "超时" in event["message"]
                finished = await state(ws, lambda s: s["phase"] == "finished")
                assert finished["turn_deadline_at"] is None
                assert finished["turn_duration_seconds"] is None
                assert (await receive(ws, "event"))["event"]["kind"] == "auto_play"
            assert room.turn_timer_task is None and room.match_recorded
            for index, entry in enumerate(profiles):
                profile = client.app[api.DB].get_profile(entry["profile"]["id"])
                assert profile["games_played"] == 1
                assert profile["games_won"] == (1 if index == 0 else 0)
                assert profile["win_rate"] == (100.0 if index == 0 else 0.0)
                assert profile["recent_matches"][0]["result"] == ("win" if index == 0 else "loss")
            await action(sockets, 0, "set_card_face_pack", pack_id="base")
            assert client.app[api.DB].get_profile(profiles[0]["profile"]["id"])["games_played"] == 1
            await action(sockets, 0, "restart_game", mode="rematch")
            assert not room.match_recorded and room.turn_timer_task is not None
            await action(sockets, 0, "restart_game")
            assert room.turn_timer_task is None
            await ready_start(sockets)
            assert room.turn_timer_task is not None
        assert all(task.done() for task in manager._tasks)
        assert room.turn_timer_task is None
    asyncio.run(scenario())


@pytest.mark.parametrize("mode", ["auto_bid", "notify_only", "manual_free", "delete_room"])
def test_server_timer_lifecycle_modes(mode):
    async def scenario():
        with Database(":memory:") as db:
            manager = RoomManager(db, timer_scale=0.002)
            try:
                name = "doudizhu" if mode == "auto_bid" else "free_sandbox"
                rule = load_rule(name, timing={"enabled": True, "bid_seconds": 5, "turn_seconds": 5,
                                               "timeout_action": "notify_only" if mode == "notify_only" else "auto_pass_or_play"},
                                 judging={"turn_enforced": mode != "manual_free"})
                credentials = [await manager.create_room("Host", rule_definition=rule.model_dump())]
                code = credentials[0]["room_code"]
                for index in range(1, rule.min_players):
                    credentials.append(await manager.join_room(code, f"P{index}"))
                    await manager.handle_ws_message(code, credentials[-1]["player_id"], {"type": "set_ready", "ready": True})
                await manager.handle_ws_message(code, credentials[0]["player_id"], {"type": "start_game"})
                room = manager.rooms[code]
                original = room.turn_timer_task
                if mode == "delete_room":
                    for entry in credentials:
                        await manager.handle_ws_message(code, entry["player_id"], {"type": "leave_room"})
                    assert code not in manager.rooms
                    await asyncio.sleep(0)
                    assert original.cancelled()
                elif mode == "manual_free":
                    assert original is None
                else:
                    await asyncio.sleep(0.025)
                    if mode == "auto_bid":
                        assert any(log["action"] == "bid" and log["score"] == 0 for log in room.engine.state.action_log)
                    else:
                        assert sum(log["action"] == "timeout_notice" for log in room.engine.state.action_log) == 1
                        assert room.turn_timer_task is None
                        assert room.turn_deadline_at is None
            finally:
                await manager.close()
            assert all(task.done() for task in manager._tasks)
    asyncio.run(scenario())


def test_profiles_http_auth_validation_and_publication(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            created = await rest(client, "POST", "/api/v1/profiles", 201, json={"nickname": "Alice"})
            profile, token = created["profile"], created["profile_token"]
            profile_id = profile["id"]
            path = f"/api/v1/profiles/{profile_id}"
            fetched = await rest(client, "GET", path)
            assert fetched == {"profile": profile}
            assert token not in json.dumps(fetched) and "token_hash" not in json.dumps(fetched)
            assert profile["recent_matches"] == [] and profile["win_rate"] == 0
            await rest(client, "PUT", path, 401, json={"nickname": "Bob"})
            await rest(client, "PUT", path, 403, headers={"X-Profile-Token": "wrong"}, json={"nickname": "Bob"})
            headers = {"X-Profile-Token": token}
            changed = await rest(client, "PUT", path, headers=headers,
                                 json={"nickname": "Bob", "bio": "Hello", "title": "牌桌常客",
                                       "avatar_url": "preset:crown", "favorite_pack_id": "base"})
            assert changed["profile"]["nickname"] == "Bob"
            assert changed["profile"]["bio"] == "Hello"
            assert changed["profile"]["title"] == "牌桌常客"
            assert changed["profile"]["avatar_url"] == "preset:crown"
            await rest(client, "PUT", path, json={"profile_token": token, "favorite_pack_id": "custom_pack"})
            for data in ({"bio": "x" * 161}, {"title": "x" * 25}, {"nickname": " "},
                         {"avatar_url": "preset:unknown"}, {"avatar_url": "/uploads/avatars/forged.webp"},
                         {"avatar_url": "https://example.com/avatar.png"}, {"games_won": 999}):
                await rest(client, "PUT", path, 400, headers=headers, json=data)
            await rest(client, "POST", "/api/v1/profiles", 400,
                       json={"nickname": "N", "avatar_url": "/uploads/avatars/forged.webp"})
            published = {"rule_definition": load_rule("run_fast").model_dump(), "author_profile_id": profile_id}
            await rest(client, "POST", "/api/v1/community/rules", 401, json=published)
            await rest(client, "POST", "/api/v1/community/rules", 403, json=published,
                       headers={"X-Profile-Token": "wrong"})
            rule = await rest(client, "POST", "/api/v1/community/rules", 201, json=published, headers=headers)
            assert rule["author_profile_id"] == profile_id
            assert (await rest(client, "GET", path))["profile"]["rules_published"] == 1
    asyncio.run(scenario())


async def avatar_upload(client, path, token, raw, status=200):
    data = FormData()
    data.add_field("file", BytesIO(raw), filename="avatar.png", content_type="image/png")
    return await rest(client, "POST", path, status, headers={"X-Profile-Token": token}, data=data)


def test_avatar_upload_replace_delete_and_limits(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            created = await rest(client, "POST", "/api/v1/profiles", 201, json={"nickname": "Avatar"})
            profile_id, token = created["profile"]["id"], created["profile_token"]
            path = f"/api/v1/profiles/{profile_id}/avatar"
            await rest(client, "POST", path, 401)
            await rest(client, "DELETE", path, 401)
            await avatar_upload(client, path, "wrong", image_bytes(), 403)
            await rest(client, "DELETE", path, 403, headers={"X-Profile-Token": "wrong"})
            previous = None
            for fmt in ("PNG", "JPEG"):
                response = await avatar_upload(client, path, token, image_bytes(fmt))
                url = response["profile"]["avatar_url"]
                assert url != previous
                async with client.get(url) as served:
                    assert served.status == 200 and "immutable" in served.headers["Cache-Control"]
                    with Image.open(BytesIO(await served.read())) as image:
                        assert image.size == (256, 256) and image.format == "WEBP"
                if previous:
                    await rest(client, "GET", previous, 404)
                previous = url
            await avatar_upload(client, path, token, b"not an image", 400)
            await avatar_upload(client, path, token, b"x" * (MAX_UPLOAD_SIZE + 1), 413)
            async def chunks():
                for _ in range(81):
                    yield b"x" * (64 * 1024)
            data = FormData()
            data.add_field("file", chunks(), filename="big.png", content_type="image/png")
            await rest(client, "POST", path, 413, headers={"X-Profile-Token": token}, data=data)
            for malicious in ("%2e%2e%2fprivate.webp", "bad.png", "a.webp%00", "..\\private.webp"):
                await rest(client, "GET", URL("/uploads/avatars/" + malicious, encoded=True), 404)
            deleted = await rest(client, "DELETE", path, headers={"X-Profile-Token": token})
            assert deleted["profile"]["avatar_url"] is None
            await rest(client, "GET", previous, 404)
            assert list((tmp_path / "uploads/avatars").glob("*.webp")) == []
    asyncio.run(scenario())


def test_avatar_media_crop_rollback_and_ownership(tmp_path, monkeypatch):
    with Database(":memory:") as db:
        profile, _ = db.create_profile("Art")
        profile_id = profile["id"]
        with Image.new("RGB", (600, 200), "red") as image:
            # Only the central square should survive the crop.
            image.paste("blue", (200, 0, 400, 200))
            output = BytesIO()
            image.save(output, format="PNG")
        saved = save_profile_avatar(db, profile_id, output.getvalue(), tmp_path)
        old_path = tmp_path / saved["avatar_url"].split("/")[-1]
        with Image.open(old_path) as cropped:
            assert cropped.size == (256, 256)
            red, green, blue = cropped.convert("RGB").getpixel((128, 128))
            assert blue > 200 and red < 20
        with monkeypatch.context() as scoped:
            scoped.setattr(db, "set_profile_avatar", lambda *args: (_ for _ in ()).throw(RuntimeError("DB failure")))
            with pytest.raises(RuntimeError):
                save_profile_avatar(db, profile_id, image_bytes(), tmp_path)
            with pytest.raises(RuntimeError):
                remove_profile_avatar(db, profile_id, tmp_path)
        assert list(tmp_path.glob("*.webp")) == [old_path]
        for unsafe in ("../escape", "tiny", "a/bcdefgh"):
            with pytest.raises(ValueError):
                save_profile_avatar(db, unsafe, image_bytes(), tmp_path)
        other, _ = db.create_profile("Other")
        db.update_profile(other["id"], avatar_url=saved["avatar_url"])
        remove_profile_avatar(db, other["id"], tmp_path)
        assert old_path.exists()
        remove_profile_avatar(db, profile_id, tmp_path)
        assert not old_path.exists()


@pytest.mark.parametrize("finish_action", ["propose_vote", "cast_vote", "play_cards"])
def test_room_profiles_refresh_and_match_stats_once(tmp_path, finish_action):
    async def scenario():
        async with client_for(tmp_path) as client:
            created = await rest(client, "POST", "/api/v1/profiles", 201,
                                 json={"nickname": "Profile", "avatar_url": "preset:spade", "title": "牌桌常客"})
            profile_id, token = created["profile"]["id"], created["profile_token"]
            rule = load_rule("run_fast" if finish_action == "play_cards" else "free_sandbox",
                             dealing={"initial_hand_size": 1}, timing={"enabled": False}).model_dump()
            host = await rest(client, "POST", "/api/v1/rooms", 201,
                              json={"nickname": "Host", "rule_definition": rule, "profile_id": profile_id,
                                    "profile_token": token})
            code = host["room_code"]
            guest_profile, guest_token = client.app[api.DB].create_profile("Guest profile")
            guest = await rest(client, "POST", f"/api/v1/rooms/{code}/join",
                               json={"nickname": "Guest", "profile_id": guest_profile["id"],
                                     "profile_token": guest_token})
            sockets = [await connect(client, entry) for entry in (host, guest)]
            for ws in sockets:
                snapshot = await state(ws, lambda s: all(p["connected"] for p in s["players"]))
                seat = player(snapshot, host["player_id"])
                assert (seat["profile_id"], seat["avatar_url"], seat["title"]) == (profile_id, "preset:spade", "牌桌常客")
            await rest(client, "PUT", f"/api/v1/profiles/{profile_id}", headers={"X-Profile-Token": token},
                       json={"nickname": "Refreshed", "title": "新称号", "avatar_url": "preset:heart"})
            for ws in sockets:
                seat = player(await state(ws), host["player_id"])
                assert seat["nickname"] == "Refreshed" and seat["title"] == "新称号" and seat["avatar_url"] == "preset:heart"
            await avatar_upload(client, f"/api/v1/profiles/{profile_id}/avatar", token, image_bytes())
            for ws in sockets:
                assert player(await state(ws), host["player_id"])["avatar_url"].startswith("/uploads/avatars/")
            await rest(client, "DELETE", f"/api/v1/profiles/{profile_id}/avatar", headers={"X-Profile-Token": token})
            for ws in sockets:
                assert player(await state(ws), host["player_id"])["avatar_url"] is None
            snapshots = await ready_start(sockets)
            if finish_action == "play_cards":
                card_id = player(snapshots[0], host["player_id"])["hand"][0]["id"]
                snapshots = await action(sockets, 0, "play_cards", card_ids=[card_id])
            elif finish_action == "propose_vote":
                snapshots = await action(sockets, 1, "propose_vote", target_player_id=host["player_id"], verdict="win")
            else:
                snapshots = await action(sockets, 0, "propose_vote", target_player_id=host["player_id"], verdict="win")
                vote_id = snapshots[0]["active_vote"]["id"]
                snapshots = await action(sockets, 1, "cast_vote", vote_id=vote_id, decision="agree")
            assert snapshots[0]["phase"] == "finished"
            for _ in range(2):
                await action(sockets, 0, "set_card_face_pack", pack_id="base")
            profile = client.app[api.DB].get_profile(profile_id)
            assert profile["games_played"] == profile["games_won"] == 1 and profile["win_rate"] == 100.0
            assert len(profile["recent_matches"]) == 1
            entry = profile["recent_matches"][0]
            assert entry["room_code"] == code and entry["rule_name"] == rule["name"] and entry["finished_at"]
            assert len(entry["players"]) == 2
            loser = client.app[api.DB].get_profile(guest_profile["id"])
            assert loser["games_played"] == 1 and loser["games_won"] == 0 and loser["win_rate"] == 0.0
    asyncio.run(scenario())


def test_profile_persistence_concurrency_recent_limit_and_migration(tmp_path):
    path = tmp_path / "profiles.db"
    with Database(path) as db:
        profile, token = db.create_profile("Persisted")
    with Database(path) as first, Database(path) as second:
        profile_id = profile["id"]
        assert first.verify_profile_token(profile_id, token)
        assert not first.verify_profile_token(profile_id, "wrong")
        assert not first.verify_profile_token("nonexistent", token)
        def record(index):
            db = first if index % 2 else second
            db.record_match_result(profile_id, {"room_code": str(index)}, index % 3 == 0)
        with ThreadPoolExecutor(max_workers=6) as executor:
            list(executor.map(record, range(30)))
        updated = first.get_profile(profile_id)
        assert updated["games_played"] == 30 and updated["games_won"] == 10
        assert updated["win_rate"] == 33.3 and len(updated["recent_matches"]) == 20
        first.record_match_result(profile_id, {"room_code": "newest"}, False)
        assert first.get_profile(profile_id)["recent_matches"][0]["room_code"] == "newest"
        assert first.record_match_result("missing_id", {}, False) is None
        row = first._connection.execute("SELECT token_hash FROM player_profiles WHERE id=?", (profile_id,)).fetchone()
        assert token != row[0] and len(row[0]) == 64
    # Simulate a database from before the nullable author column was introduced.
    with closing(sqlite3.connect(path)) as connection, connection:
        connection.execute("DROP INDEX rules_profile")
        connection.execute("ALTER TABLE community_rules DROP COLUMN author_profile_id")
    with Database(path) as db:
        assert db.get_profile(profile_id)["games_played"] == 31
        rule = db.publish_rule(load_rule("run_fast"), author_profile_id=profile_id)
        assert db.get_profile(profile_id)["rules_published"] == 1
        db.delete_rule(rule["id"])
        assert db.get_profile(profile_id)["rules_published"] == 0


def test_network_categories_and_adapter_names():
    interfaces = [("198.18.0.1", "Meta"), ("169.254.24.192", "Ethernet"),
                  ("127.0.0.1", "Loopback"), ("0.1.2.3", "Unknown"),
                  ("10.3.47.237", "Wi-Fi"), ("192.168.1.10", "Ethernet"),
                  ("100.88.1.2", "Tailscale"), ("172.28.1.2", "ZeroTier One"),
                  ("10.1.1.2", "vEthernet (WSL)"), ("8.8.8.8", "Public"), ("bad", "")]
    info = network.network_info(8000, interfaces=interfaces)
    assert info["local_urls"] == ["http://localhost:8000"]
    assert info["lan_urls"] == ["http://10.3.47.237:8000", "http://192.168.1.10:8000"]
    assert info["vpn_mesh_urls"] == ["http://100.88.1.2:8000", "http://172.28.1.2:8000"]
    assert set(info["virtual_nics_filtered"]) == {"198.18.0.1", "169.254.24.192", "127.0.0.1", "0.1.2.3", "10.1.1.2"}
    assert info["urls"] == info["local_urls"] + info["lan_urls"] + info["vpn_mesh_urls"]
    assert info["tunnel"]["status"] == "off"


@pytest.mark.parametrize("name", network.VIRTUAL_NAMES)
def test_virtual_nic_names(name):
    groups = network.classify_interfaces([("192.168.7.8", f"Adapter {name.upper()}")])
    assert not groups["lan_ips"] and groups["virtual_nics_filtered"] == ["192.168.7.8"]


def test_localized_ipconfig_and_offline_discovery(monkeypatch):
    output = "以太网适配器 Meta:\n   IPv4 地址 . . . : 198.18.0.1\n无线局域网适配器 WLAN:\n   IPv4 地址 . . . : 10.3.47.237\n"
    assert network.parse_ipconfig(output) == {"198.18.0.1": "以太网适配器 Meta", "10.3.47.237": "无线局域网适配器 WLAN"}
    def offline(*args, **kwargs):
        raise OSError("offline")
    with monkeypatch.context() as scoped:
        scoped.setattr(network.socket, "socket", offline)
        scoped.setattr(network.socket, "getaddrinfo", offline)
        scoped.setattr(network.subprocess, "run", offline)
        assert network.discover_interfaces() == []


@pytest.mark.parametrize("explicit", [None, "https://cards.example.com"])
def test_server_info_public_forwarded_and_tunnel(tmp_path, monkeypatch, explicit):
    monkeypatch.setattr(network, "discover_interfaces", lambda: [("198.18.0.1", "Meta"), ("10.3.47.237", "Wi-Fi"), ("100.88.1.2", "Tailscale")])
    async def scenario():
        async with client_for(tmp_path, public_url=explicit, trusted_proxies={"127.0.0.1"}) as client:
            headers = {"X-Forwarded-Proto": "https", "X-Forwarded-Host": "proxy.example.com"}
            info = await rest(client, "GET", "/api/v1/server-info", headers=headers)
            assert info["public_url"] == (explicit or "https://proxy.example.com")
            assert info["urls"][0] == info["public_url"]
            assert info["lan_urls"] == ["http://10.3.47.237:8000"]
            assert info["vpn_mesh_urls"] == ["http://100.88.1.2:8000"]
            manager = client.app[api.TUNNEL]
            manager.public_url, manager.status = "https://live.trycloudflare.com", "running"
            info = await rest(client, "GET", "/api/v1/server-info", headers=headers)
            assert info["public_url"] == (explicit or "https://live.trycloudflare.com")
    asyncio.run(scenario())


@pytest.mark.parametrize("provider,line,expected", [
    ("cloudflared", "INF | https://random-123.trycloudflare.com |", "https://random-123.trycloudflare.com"),
    ("cloudflared", "waiting for tunnel...", None),
    ("cloudflared", "https://fake.trycloudflare.com.evil.test", None),
    ("localhost.run", "tunneled at https://abc123.lhr.life", "https://abc123.lhr.life"),
    ("localhost.run", "URL: https://cards.localhost.run\n", "https://cards.localhost.run"),
    ("localhost.run", "Welcome to localhost.run", None),
    ("off", "https://abc.lhr.life", None),
])
def test_tunnel_url_parsing(provider, line, expected):
    assert tunnel.parse_tunnel_url(provider, line) == expected


@pytest.mark.parametrize("available,expected", [("cloudflared", "cloudflared"), ("ssh", "localhost.run"), (None, None)])
def test_tunnel_auto_selection_and_local_forward(monkeypatch, available, expected):
    monkeypatch.setattr(tunnel.shutil, "which", lambda name: name if name == available else None)
    async def scenario():
        manager = tunnel.TunnelManager(9123, "auto")
        # Selection is tested without launching any external network connection.
        with patch.object(manager, "_run", new=idle):
            await manager.start()
            assert manager.provider == expected
            if expected is None:
                assert manager.status == "error" and "PATH" in manager.error
            else:
                command = manager._command()
                assert any("127.0.0.1:9123" in value for value in command)
                assert not any("0.0.0.0" in value for value in command)
                if expected == "cloudflared":
                    assert manager._command(http2=True)[-2:] == ["--protocol", "http2"]
            task = manager.task
            await manager.stop()
            assert task is None or task.done()
            assert manager.status == "off"
    async def idle():
        await asyncio.Event().wait()
    asyncio.run(scenario())


def test_tunnel_process_lifecycle_and_app_cleanup(tmp_path, monkeypatch):
    processes = []
    class FakeProcess:
        def __init__(self):
            self.stdout = asyncio.StreamReader()
            self.stdout.feed_data(b"URL: https://public-123.trycloudflare.com\n")
            self.returncode = None
            self.terminated = asyncio.Event()
        def terminate(self):
            self.returncode = 0
            self.stdout.feed_eof()
            self.terminated.set()
        async def wait(self):
            await self.terminated.wait()
            return self.returncode
    async def spawn(*args, **kwargs):
        process = FakeProcess()
        processes.append((process, args))
        return process
    monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
    monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", spawn)
    async def scenario():
        async with client_for(tmp_path, tunnel="cloudflared") as client:
            manager = client.app[api.TUNNEL]
            for _ in range(20):
                await asyncio.sleep(0)
                if manager.status == "running":
                    break
            assert manager.status == "running" and manager.public_url == "https://public-123.trycloudflare.com"
            assert "http://127.0.0.1:8000" in processes[0][1]
        assert processes[0][0].returncode == 0
        assert manager.task is None and manager.process is None
    asyncio.run(scenario())


def test_tunnel_stop_during_spawn_retains_and_terminates_process(monkeypatch):
    async def scenario():
        started, release = asyncio.Event(), asyncio.Event()
        class Process:
            returncode = None
            def __init__(self):
                self.stdout = asyncio.StreamReader()
            def terminate(self):
                self.returncode = 0
                self.stdout.feed_eof()
            async def wait(self):
                return self.returncode
        process = Process()
        async def delayed_spawn(*args, **kwargs):
            started.set()
            await release.wait()
            return process
        monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
        monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", delayed_spawn)
        manager = tunnel.TunnelManager(8000, "cloudflared")
        await manager.start()
        await started.wait()
        stopping = asyncio.create_task(manager.stop())
        await asyncio.sleep(0)
        release.set()
        await stopping
        assert process.returncode == 0 and manager.task is None and manager.process is None
    asyncio.run(scenario())


def test_tunnel_http2_fallback_without_external_internet(monkeypatch):
    commands, processes = [], []
    class Process:
        def __init__(self, attempt):
            self.returncode = 1 if attempt == 0 else None
            self.stdout = asyncio.StreamReader()
            self.ended = asyncio.Event()
            if attempt == 0:
                self.stdout.feed_eof()
                self.ended.set()
            else:
                self.stdout.feed_data(b"https://fallback.trycloudflare.com\n")
        async def wait(self):
            await self.ended.wait()
            return self.returncode
        def terminate(self):
            self.returncode = 0
            self.stdout.feed_eof()
            self.ended.set()
    async def spawn(*args, **kwargs):
        process = Process(len(processes))
        commands.append(args)
        processes.append(process)
        return process
    monkeypatch.setattr(tunnel.shutil, "which", lambda name: name)
    monkeypatch.setattr(tunnel.asyncio, "create_subprocess_exec", spawn)
    async def scenario():
        manager = tunnel.TunnelManager(8000, "cloudflared")
        try:
            await manager.start()
            for _ in range(30):
                await asyncio.sleep(0)
                if manager.status == "running":
                    break
            assert manager.status == "running"
            assert len(commands) == 2 and commands[1][-2:] == ("--protocol", "http2")
            assert manager.public_url == "https://fallback.trycloudflare.com"
        finally:
            await manager.stop()
        assert all(process.returncode is not None for process in processes)
    asyncio.run(scenario())


@pytest.mark.parametrize("url", ["javascript:alert(1)", "https://user:secret@example.com",
                                  "https://example.com?q=secret", "https://example.com/#fragment",
                                  "https://example.com\r\nInjected", "http://example.com:bad"])
def test_public_url_validation(url):
    with pytest.raises(ValueError):
        network.normalize_public_url(url)


def test_public_url_and_tunnel_cli_environment(monkeypatch, capsys):
    import xcard.__main__ as launcher
    calls = []
    monkeypatch.setenv("XCARD_PUBLIC_URL", "https://env.example.com/")
    monkeypatch.setenv("XCARD_TUNNEL", "localhost.run")
    monkeypatch.setattr(network, "discover_interfaces", lambda: [])
    monkeypatch.setattr(launcher, "create_app", lambda **kwargs: calls.append(kwargs) or object())
    monkeypatch.setattr(launcher.web, "run_app", lambda *args, **kwargs: None)
    monkeypatch.setattr("sys.argv", ["run.py", "--port", "9123"])
    launcher.main()
    assert calls[-1]["public_url"] == "https://env.example.com/" and calls[-1]["tunnel"] == "localhost.run"
    assert "https://env.example.com" in capsys.readouterr().out
    monkeypatch.setattr("sys.argv", ["run.py", "--public-url", "https://cli.example.com", "--tunnel", "off"])
    launcher.main()
    assert calls[-1]["public_url"] == "https://cli.example.com" and calls[-1]["tunnel"] == "off"


def test_eliminated_profile_results_and_new_round_reset():
    async def scenario():
        with Database(":memory:") as db:
            created = [db.create_profile(f"P{index}") for index in range(3)]
            profiles = [entry[0] for entry in created]
            manager = RoomManager(db)
            try:
                host = await manager.create_room("Host", profile_id=profiles[0]["id"],
                                                 profile_token=created[0][1],
                                                 rule_definition=load_rule("free_sandbox").model_dump())
                code = host["room_code"]
                entries = [host]
                for index in (1, 2):
                    entry = await manager.join_room(code, f"P{index}", profile_id=profiles[index]["id"],
                                                    profile_token=created[index][1])
                    entries.append(entry)
                    await manager.handle_ws_message(code, entry["player_id"], {"type": "set_ready", "ready": True})
                async def send(index, kind, **data):
                    await manager.handle_ws_message(code, entries[index]["player_id"], {"type": kind, **data})
                await send(0, "start_game")
                room = manager.rooms[code]
                await send(0, "propose_vote", target_player_id=entries[2]["player_id"], verdict="eliminate")
                await send(1, "cast_vote", vote_id=room.engine.state.active_vote.id, decision="agree")
                assert room.engine._player(entries[2]["player_id"]).eliminated
                assert all(db.get_profile(p["id"])["games_played"] == 0 for p in profiles)
                await send(1, "propose_vote", target_player_id=entries[0]["player_id"], verdict="win")
                await send(2, "cast_vote", vote_id=room.engine.state.active_vote.id, decision="agree")
                assert db.get_profile(profiles[2]["id"])["recent_matches"][0]["result"] == "eliminated"
                assert room.match_recorded
                await send(0, "restart_game", mode="rematch")
                assert not room.match_recorded
                await send(1, "propose_vote", target_player_id=entries[0]["player_id"], verdict="win")
                await send(2, "cast_vote", vote_id=room.engine.state.active_vote.id, decision="agree")
                assert all(db.get_profile(p["id"])["games_played"] == 2 for p in profiles)
            finally:
                await manager.close()
    asyncio.run(scenario())
