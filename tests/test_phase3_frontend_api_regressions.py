"""API and storage regressions from the Phase 3 frontend review."""

import asyncio
from pathlib import Path

import pytest

from test_server_integration import client_for, player, rest
from xcard.server import api
from xcard.storage.database import Database


ROOT = Path(__file__).resolve().parents[1]


def test_community_pagination_and_official_presets_beyond_first_page(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            db = client.app[api.DB]
            official = db.list_rules(official_only=True)["items"]
            rule = db.get_rule("doudizhu")["rule_definition"]
            for index in range(55):
                db.publish_rule(rule, name=f"Community {index}", tags=["phase3"])

            first = await rest(client, "GET", "/api/v1/community/rules")
            assert (first["limit"], first["offset"], len(first["items"])) == (50, 0, 50)
            assert first["total"] == 55 + len(official)
            assert all(not item["is_official"] for item in first["items"])

            second = await rest(client, "GET", "/api/v1/community/rules?offset=50")
            assert (second["limit"], second["offset"]) == (50, 50)
            assert second["total"] == first["total"]
            assert len(second["items"]) == first["total"] - 50
            ids = [item["id"] for item in first["items"] + second["items"]]
            assert len(ids) == len(set(ids)) == first["total"]

            presets = await rest(client, "GET", "/api/v1/community/rules?official_only=true&limit=100")
            assert presets["total"] == len(official)
            assert {item["id"] for item in presets["items"]} == {item["id"] for item in official}
            assert all(item["is_official"] for item in presets["items"])
            page = await rest(client, "GET", "/api/v1/community/rules?official_only=true&limit=1&offset=1")
            assert (page["total"], page["limit"], page["offset"]) == (len(official), 1, 1)
            assert page["items"] == presets["items"][1:2]

            unfiltered = await rest(client, "GET", "/api/v1/community/rules?official_only=false&limit=100")
            assert unfiltered["total"] == first["total"]
            filtered = await rest(client, "GET", "/api/v1/community/rules?tag=phase3&limit=7&offset=49")
            assert (filtered["total"], len(filtered["items"])) == (55, 6)
            empty = await rest(client, "GET", "/api/v1/community/rules?offset=1000")
            assert empty["items"] == [] and empty["total"] == first["total"]
    asyncio.run(scenario())


@pytest.mark.parametrize("query", [
    "limit=0", "limit=101", "limit=-1", "limit=1.5", "limit=nope",
    "offset=-1", "offset=1.5", "offset=nope", "official_only=nope", "official_only=1",
])
def test_community_rejects_invalid_pagination_and_official_flag(tmp_path, query):
    async def scenario():
        async with client_for(tmp_path) as client:
            error = await rest(client, "GET", "/api/v1/community/rules?" + query, 400)
            assert error["code"] == "invalid_request"
    asyncio.run(scenario())


def test_storage_pagination_uses_same_filtered_total_and_order():
    with Database(":memory:") as db:
        db.seed_official_presets(ROOT / "presets")
        definition = db.get_rule("doudizhu")["rule_definition"]
        for index in range(5):
            db.publish_rule(definition, name=f"Page {index}", tags=["pagination"])
        all_rules = db.list_rules(limit=100)
        for official_only in (None, False, True):
            expected = db.list_rules(limit=100, official_only=official_only)
            pages = [db.list_rules(limit=2, offset=offset, official_only=official_only)
                     for offset in range(0, expected["total"], 2)]
            assert [item for page in pages for item in page["items"]] == expected["items"]
            assert all(page["total"] == expected["total"] for page in pages)
        assert db.list_rules(official_only=False)["total"] == all_rules["total"]
        assert db.list_rules(official_only=True, tag="pagination")["total"] == 0
        assert db.list_rules(tag="pagination", limit=2, offset=4)["total"] == 5
        for kwargs in ({"limit": 0}, {"limit": 101}, {"offset": -1},
                       {"limit": True}, {"offset": 1.5}, {"official_only": "true"}):
            with pytest.raises(ValueError):
                db.list_rules(**kwargs)


def test_room_and_pack_errors_are_distinct_and_authentication_precedes_pack_lookup(tmp_path):
    async def scenario():
        async with client_for(tmp_path) as client:
            missing = await rest(client, "POST", "/api/v1/rooms/MISS/join", 404,
                                 json={"nickname": "Guest", "card_face_pack_id": "missing"})
            assert missing["code"] == "room_not_found"
            missing = await rest(client, "GET", "/api/v1/rooms/MISS", 404)
            assert missing["code"] == "room_not_found"
            missing = await rest(client, "POST", "/api/v1/rooms", 404,
                                 json={"nickname": "Host", "card_face_pack_id": "missing"})
            assert missing["code"] == "pack_not_found"
            host = await rest(client, "POST", "/api/v1/rooms", 201, json={"nickname": "Host"})
            path = f"/api/v1/rooms/{host['room_code']}/join"
            missing = await rest(client, "POST", path, 404,
                                 json={"nickname": "Guest", "card_face_pack_id": "missing"})
            assert missing["code"] == "pack_not_found"
            for pid, token in ((host["player_id"], "wrong"), ("unknown", host["player_token"])):
                denied = await rest(client, "POST", path, 403, json={
                    "nickname": "Host", "player_id": pid, "player_token": token,
                    "card_face_pack_id": "missing",
                })
                assert denied["code"] == "unauthorized"
            assert len(client.app[api.ROOMS]._room(host["room_code"]).players) == 1
    asyncio.run(scenario())


@pytest.mark.parametrize("rule_id,phase", [("doudizhu", "bidding"), ("free_sandbox", "playing")])
@pytest.mark.parametrize("deletion", ["api", "database"])
def test_reconnect_deleted_equipped_pack_reclaims_active_seat_with_base(tmp_path, rule_id, phase, deletion):
    async def scenario():
        async with client_for(tmp_path) as client:
            pack = await rest(client, "POST", "/api/v1/card-faces", 201, json={"name": "Temporary"})
            host = await rest(client, "POST", "/api/v1/rooms", 201, json={
                "nickname": "Host", "rule_id": rule_id, "card_face_pack_id": pack["id"],
            })
            code, pid = host["room_code"], host["player_id"]
            manager = client.app[api.ROOMS]
            for index in range(1, host["room"]["min_players"]):
                guest = await rest(client, "POST", f"/api/v1/rooms/{code}/join",
                                   json={"nickname": f"Guest {index}"})
                await manager.handle_ws_message(code, guest["player_id"], {"type": "set_ready", "ready": True})
            await manager.handle_ws_message(code, pid, {"type": "start_game"})
            room = manager._room(code)
            before = room.to_snapshot(pid, client.app[api.DB])
            assert before["phase"] == phase
            assert player(before, pid)["card_face_pack_id"] == pack["id"]
            await manager.handle_ws_message(code, pid, {"type": "leave_room"})
            assert room.player(pid).explicitly_left
            if deletion == "api":
                await rest(client, "DELETE", f"/api/v1/card-faces/{pack['id']}")
            else:
                # Also cover deletion before the room refresh has acquired its lock.
                client.app[api.DB].delete_card_face_pack(pack["id"])
            result = await rest(client, "POST", f"/api/v1/rooms/{code}/join", json={
                "nickname": "Host", "player_id": pid, "player_token": host["player_token"],
                "card_face_pack_id": pack["id"],
            })
            assert result["player_id"] == pid and result["player_token"] == host["player_token"]
            assert result["room"]["phase"] == phase
            assert player(result["room"], pid)["hand"] == player(before, pid)["hand"]
            assert player(result["room"], pid)["card_face_pack_id"] == "base"
            assert room.player(pid).card_face_pack_id == "base"
            assert room.engine._player(pid).card_face_pack_id == "base"
            assert not room.player(pid).explicitly_left
            assert len(room.players) == len(before["players"])
    asyncio.run(scenario())
