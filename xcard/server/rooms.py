"""Serialized, authenticated rooms around the transport-independent engine.

Disconnects retain seats. Explicit leave removes lobby/finished seats; during a
match it preserves hands and transfers the host to a connected player. Rooms
are deleted when all players explicitly leave, never on a network disconnect.
"""

import asyncio
from dataclasses import dataclass, field
from datetime import datetime, timezone
import re
import secrets
from uuid import uuid4

from aiohttp import web

from xcard.engine.game_engine import GameEngine, GameError
from xcard.engine.patterns import find_playable_hint
from xcard.models.rules import RuleDefinition
from xcard.storage.database import Database


class RoomError(ValueError):
    def __init__(self, message: str, code: str = "invalid_action", status: int = 400):
        super().__init__(message)
        self.code, self.status = code, status


def normalize_code(value: str) -> str:
    if not isinstance(value, str):
        raise ValueError("Room code must be a string")
    value = value.strip().upper()
    if not re.fullmatch(r"[A-Z0-9]{4,8}", value):
        raise ValueError("Room code must contain 4–8 letters or digits")
    return value


def validate_nickname(value: str) -> str:
    if not isinstance(value, str) or not 1 <= len(value.strip()) <= 24:
        raise ValueError("Nickname must contain 1–24 characters")
    return value.strip()


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


@dataclass
class RoomPlayer:
    player_id: str
    nickname: str
    player_token: str = field(repr=False)
    seat_index: int
    ready: bool = False
    connected: bool = False
    card_face_pack_id: str = "base"
    explicitly_left: bool = False


@dataclass
class SocketSender:
    ws: web.WebSocketResponse
    queue: asyncio.Queue = field(default_factory=lambda: asyncio.Queue(maxsize=64))
    task: asyncio.Task | None = None
    failing: bool = False


@dataclass
class Room:
    room_code: str
    rule_id: str | None
    engine: GameEngine
    players: list[RoomPlayer] = field(default_factory=list)
    sockets: dict[str, web.WebSocketResponse] = field(default_factory=dict, repr=False)
    senders: dict[str, SocketSender] = field(default_factory=dict, repr=False)
    lock: asyncio.Lock = field(default_factory=asyncio.Lock, repr=False)
    chat_history: list[dict] = field(default_factory=list)

    @property
    def rule(self) -> RuleDefinition:
        return self.engine.rule

    @property
    def host_player_id(self) -> str | None:
        return self.engine.host_player_id

    def player(self, player_id: str) -> RoomPlayer:
        for player in self.players:
            if player.player_id == player_id:
                return player
        raise RoomError("Unknown player", "unauthorized", 403)

    def summary(self) -> dict:
        return {
            "room_code": self.room_code, "rule_id": self.rule_id,
            "rule_name": self.rule.name, "player_count": len(self.players),
            "max_players": min(4, self.rule.max_players),
            "phase": self.engine.state.phase,
            "dealing_mode": self.rule.dealing.mode,
            "judging_mode": self.rule.judging.mode,
        }

    def to_snapshot(self, viewer_player_id: str, db: Database) -> dict:
        state = self.engine.to_snapshot(viewer_player_id)
        for item in state["players"]:
            player = self.player(item["player_id"])
            try:
                pack = db.get_card_face_pack(player.card_face_pack_id)
            except KeyError:
                # A pack deletion can be waiting to refresh this locked room.
                pack = db.get_card_face_pack("base")
            item.update(ready=player.ready, connected=player.connected,
                        card_face_pack_id=player.card_face_pack_id,
                        card_face_faces=dict(pack["faces"]))
        state.update(self.summary(), host_player_id=self.host_player_id,
                     min_players=self.rule.min_players,
                     chat_history=[dict(m) for m in self.chat_history[-50:]])
        return state


class RoomManager:
    SEND_TIMEOUT = 5.0
    CLOSE_TIMEOUT = 2.0

    def __init__(self, db: Database):
        self.db = db
        self.rooms: dict[str, Room] = {}
        self.closing = False
        self._tasks: set[asyncio.Task] = set()

    def _spawn(self, coroutine) -> asyncio.Task:
        task = asyncio.create_task(coroutine)
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)
        return task

    def _room(self, code: str) -> Room:
        try:
            return self.rooms[normalize_code(code)]
        except KeyError:
            raise RoomError("Room not found", "room_not_found", 404) from None

    def _live(self, room: Room) -> None:
        if self.closing or self.rooms.get(room.room_code) is not room:
            raise RoomError("Room is closed", "room_not_found", 404)

    def _rule(self, rule_id: str | None, definition: dict | None) -> tuple[str | None, RuleDefinition]:
        if rule_id is not None:
            if not isinstance(rule_id, str):
                raise ValueError("Rule ID must be a string")
            return rule_id, RuleDefinition.model_validate(self.db.get_rule(rule_id)["rule_definition"])
        if definition is not None:
            rule = RuleDefinition.model_validate(definition)
            return rule.id, rule
        return self._rule("doudizhu", None)

    def _pack(self, pack_id: str) -> None:
        if not isinstance(pack_id, str):
            raise ValueError("Pack ID must be a string")
        try:
            self.db.get_card_face_pack(pack_id)
        except KeyError:
            raise RoomError("Card face pack not found", "pack_not_found", 404) from None

    def list_rooms(self) -> list[dict]:
        return [r.summary() for r in self.rooms.values()]

    def get_room_public(self, room_code: str) -> dict:
        return self._room(room_code).summary()

    async def create_room(self, nickname: str, rule_id: str | None = None,
                          rule_definition: dict | None = None, room_code: str | None = None,
                          card_face_pack_id: str = "base") -> dict:
        name = validate_nickname(nickname)
        rule_id, rule = self._rule(rule_id, rule_definition)
        self._pack(card_face_pack_id)
        if self.closing:
            raise RoomError("Server is shutting down", "unavailable", 503)
        code = normalize_code(room_code) if room_code is not None else ""
        if code and code in self.rooms:
            raise RoomError("Room code already exists", "room_conflict", 409)
        while not code or code in self.rooms:
            code = "".join(secrets.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(6))
        player = RoomPlayer(uuid4().hex, name, secrets.token_urlsafe(24), 0,
                            ready=True, card_face_pack_id=card_face_pack_id)
        engine = GameEngine(rule, host_player_id=player.player_id)
        engine.add_player(player.player_id, name, card_face_pack_id)
        room = Room(code, rule_id, engine, [player])
        # No await before insertion: room-code allocation is atomic on the loop.
        self.rooms[code] = room
        return self._credentials(room, player)

    def _credentials(self, room: Room, player: RoomPlayer) -> dict:
        return {"room_code": room.room_code, "player_id": player.player_id,
                "player_token": player.player_token,
                "room": room.to_snapshot(player.player_id, self.db)}

    async def join_room(self, room_code: str, nickname: str, player_id: str | None = None,
                        player_token: str | None = None, card_face_pack_id: str = "base") -> dict:
        room = self._room(room_code)
        async with room.lock:
            self._live(room)
            if player_id is not None or player_token is not None:
                player = self.authenticate_ws(room_code, player_id, player_token)
                try:
                    self._pack(card_face_pack_id)
                except RoomError as exc:
                    if exc.code != "pack_not_found":
                        raise
                    card_face_pack_id = "base"
                player.explicitly_left = False
                self._repair_host(room, player)
                player.card_face_pack_id = card_face_pack_id
                room.engine._player(player.player_id).card_face_pack_id = card_face_pack_id
            else:
                self._pack(card_face_pack_id)
                name = validate_nickname(nickname)
                if room.engine.state.phase != "lobby":
                    raise RoomError("New players can only join the lobby")
                if len(room.players) >= min(4, room.rule.max_players):
                    raise RoomError("Room is full", "room_full", 409)
                player = RoomPlayer(uuid4().hex, name, secrets.token_urlsafe(24),
                                    len(room.players), card_face_pack_id=card_face_pack_id)
                room.engine.add_player(player.player_id, name, card_face_pack_id)
                room.players.append(player)
            await self._broadcast_state(room)
            return self._credentials(room, player)

    def authenticate_ws(self, room_code: str, player_id: str, token: str) -> RoomPlayer:
        player = self._room(room_code).player(player_id)
        if not isinstance(token, str) or not secrets.compare_digest(
                player.player_token.encode(), token.encode()):
            raise RoomError("Invalid player credentials", "unauthorized", 403)
        return player

    async def _send(self, room: Room, player_id: str, message: dict) -> None:
        # Called under room.lock: enqueue snapshots in mutation order. The
        # sender runs after the lock is released and is the sole socket writer.
        sender = room.senders.get(player_id)
        if sender is None or sender.failing:
            return
        try:
            sender.queue.put_nowait(message)
        except asyncio.QueueFull:
            sender.failing = True
            self._spawn(self._send_failed(room, player_id, sender))

    async def _sender(self, room: Room, player_id: str, sender: SocketSender) -> None:
        try:
            while True:
                message = await sender.queue.get()
                await asyncio.wait_for(sender.ws.send_json(message), self.SEND_TIMEOUT)
        except (TimeoutError, ConnectionError, RuntimeError):
            await self._send_failed(room, player_id, sender)

    async def _send_failed(self, room: Room, player_id: str, sender: SocketSender) -> None:
        async with room.lock:
            if (room.sockets.get(player_id) is not sender.ws or
                    room.senders.get(player_id) is not sender):
                return
            self._remove_socket(room, player_id)
            room.player(player_id).connected = False
            # Queue a corrective snapshot immediately for the surviving peers.
            await self._broadcast_state(room)
        await self._close(sender.ws)

    def _remove_socket(self, room: Room, player_id: str):
        sender = room.senders.pop(player_id, None)
        if sender and sender.task is not asyncio.current_task():
            sender.task.cancel()
        return room.sockets.pop(player_id, None)

    async def send_error(self, code: str, pid: str, ws, error_code: str, message: str) -> None:
        room = self._room(code)
        async with room.lock:
            if room.sockets.get(pid) is ws:
                await self._send(room, pid, {"type": "error", "code": error_code, "message": message})

    async def _broadcast(self, room: Room, message: dict) -> None:
        for pid in list(room.sockets):
            await self._send(room, pid, message)

    async def _broadcast_state(self, room: Room) -> None:
        for pid in list(room.sockets):
            await self._send(room, pid, {"type": "room_state", "state": room.to_snapshot(pid, self.db)})

    async def _event(self, room: Room, kind: str, message: str) -> None:
        await self._broadcast(room, {"type": "event", "event": {
            "kind": kind, "message": message, "data": {}, "timestamp": now()}})

    async def _close(self, ws: web.WebSocketResponse) -> None:
        try:
            await asyncio.wait_for(ws.close(code=1000), timeout=self.CLOSE_TIMEOUT)
        except (TimeoutError, ConnectionError, RuntimeError):
            pass

    async def attach_ws(self, room_code: str, player_id: str, ws: web.WebSocketResponse) -> None:
        room = self._room(room_code)
        async with room.lock:
            self._live(room)
            player = room.player(player_id)
            previous = self._remove_socket(room, player_id)
            room.sockets[player_id] = ws
            sender = SocketSender(ws)
            room.senders[player_id] = sender
            sender.task = self._spawn(self._sender(room, player_id, sender))
            player.connected, player.explicitly_left = True, False
            self._repair_host(room, player)
            if previous is not None and previous is not ws:
                self._spawn(self._close(previous))
            await self._broadcast_state(room)

    async def detach_ws(self, room_code: str, player_id: str, ws: web.WebSocketResponse) -> None:
        room = self.rooms.get(normalize_code(room_code))
        if room is None:
            return
        async with room.lock:
            if room.sockets.get(player_id) is ws:
                self._remove_socket(room, player_id)
                room.player(player_id).connected = False
                await self._broadcast_state(room)

    @staticmethod
    def _repair_host(room: Room, preferred: RoomPlayer | None = None) -> None:
        active = [p for p in room.players if not p.explicitly_left]
        if any(p.player_id == room.host_player_id for p in active):
            return
        successor = (preferred if preferred in active else
                     next((p for p in active if p.connected), active[0] if active else None))
        room.engine.host_player_id = successor.player_id if successor else None
        if successor:
            successor.ready = True

    @staticmethod
    def _purge_departed(room: Room) -> None:
        room.players[:] = [p for p in room.players if not p.explicitly_left]
        RoomManager._repair_host(room)
        RoomManager._rebuild(room)

    @staticmethod
    def _host(room: Room, player_id: str) -> None:
        if room.host_player_id != player_id:
            raise RoomError("Only the host can perform this action", "forbidden", 403)

    @staticmethod
    def _lobby(room: Room) -> None:
        if room.engine.state.phase != "lobby":
            raise GameError("Action requires the lobby")

    @staticmethod
    def _rebuild(room: Room) -> None:
        engine = GameEngine(room.rule, host_player_id=room.host_player_id)
        for index, player in enumerate(room.players):
            player.seat_index = index
            engine.add_player(player.player_id, player.nickname, player.card_face_pack_id)
        room.engine = engine

    async def _leave(self, room: Room, player: RoomPlayer) -> None:
        ws = self._remove_socket(room, player.player_id)
        player.connected, player.explicitly_left = False, True
        if room.engine.state.phase in ("lobby", "finished"):
            room.players.remove(player)
            room.engine.state.players = [p for p in room.engine.state.players if p.player_id != player.player_id]
            for index, seated in enumerate(room.players):
                seated.seat_index = index
                room.engine._player(seated.player_id).seat_index = index
            if room.host_player_id == player.player_id:
                room.engine.host_player_id = room.players[0].player_id if room.players else None
                if room.players:
                    room.players[0].ready = True
            if room.engine.state.phase == "lobby":
                self._rebuild(room)
        self._repair_host(room)
        if not room.players or all(p.explicitly_left for p in room.players):
            self.rooms.pop(room.room_code, None)
        if ws is not None:
            self._spawn(self._close(ws))
        await self._broadcast_state(room)
        await self._event(room, "player_left", f"{player.nickname} 离开了房间")

    async def handle_ws_message(self, room_code: str, player_id: str, payload: dict,
                                *, source_ws: web.WebSocketResponse | None = None) -> None:
        room = self._room(room_code)
        async with room.lock:
            if source_ws is not None and room.sockets.get(player_id) is not source_ws:
                return
            try:
                self._live(room)
                player = room.player(player_id)
                if player.explicitly_left:
                    raise RoomError("Rejoin before taking actions", "unauthorized", 403)
                if not isinstance(payload, dict) or not isinstance(payload.get("type"), str):
                    raise ValueError("Message must be an object with a type")
                action, engine = payload["type"], room.engine
                if action == "ping":
                    await self._send(room, player_id, {"type": "pong"})
                    return
                if action == "set_ready":
                    self._lobby(room)
                    if type(payload["ready"]) is not bool:
                        raise ValueError("ready must be a boolean")
                    player.ready = payload["ready"]
                elif action == "set_card_face_pack":
                    self._pack(payload["pack_id"])
                    player.card_face_pack_id = payload["pack_id"]
                    engine._player(player_id).card_face_pack_id = payload["pack_id"]
                elif action == "update_rule":
                    self._host(room, player_id)
                    self._lobby(room)
                    rid, rule = self._rule(payload.get("rule_id"), payload.get("rule_definition"))
                    if len(room.players) > min(4, rule.max_players):
                        raise ValueError("Too many seated players for this rule")
                    room.engine = GameEngine(rule, host_player_id=player_id)
                    room.rule_id = rid
                    self._rebuild(room)
                    for p in room.players:
                        p.ready = p.player_id == player_id
                elif action == "start_game":
                    self._host(room, player_id)
                    self._lobby(room)
                    if any(not p.ready for p in room.players if p.player_id != player_id):
                        raise GameError("All other players must be ready")
                    engine.start_game(player_id)
                elif action == "restart_game":
                    self._host(room, player_id)
                    mode = payload.get("mode", "lobby")
                    if mode not in ("lobby", "rematch"):
                        raise ValueError("Restart mode must be lobby or rematch")
                    retained = [p for p in room.players if not p.explicitly_left]
                    if mode == "rematch" and not room.rule.min_players <= len(retained) <= min(4, room.rule.max_players):
                        raise GameError("Player count is outside the rule limits")
                    engine.restart_game(player_id)
                    self._purge_departed(room)
                    engine = room.engine
                    if not room.players:
                        self.rooms.pop(room.room_code, None)
                        return
                    for p in room.players:
                        p.ready = p.player_id == player_id
                    if mode == "rematch":
                        engine.start_game(player_id)
                elif action == "request_hint":
                    if engine.state.phase != "playing":
                        raise GameError("Hints require the playing phase")
                    previous = engine.state.current_trick_play
                    cards = find_playable_hint(engine._player(player_id).hand,
                                               previous.evaluated if previous else None, room.rule)
                    await self._send(room, player_id, {"type": "hint", "card_ids": cards or []})
                    return
                elif action == "chat":
                    text = payload["text"]
                    if not isinstance(text, str) or not 1 <= len(text.strip()) <= 300:
                        raise ValueError("Chat must contain 1–300 characters")
                    message = {"id": uuid4().hex, "player_id": player_id, "nickname": player.nickname,
                               "text": text.strip(), "timestamp": now()}
                    room.chat_history.append(message)
                    del room.chat_history[:-50]
                    await self._broadcast(room, {"type": "chat_message", "message": message})
                    return
                elif action == "leave_room":
                    await self._leave(room, player)
                    return
                else:
                    self._engine_action(engine, player_id, action, payload)
                await self._broadcast_state(room)
                await self._event(room, action, f"{player.nickname}: {action}")
            except (GameError, ValueError, KeyError) as exc:
                await self._send(room, player_id, {"type": "error", "code": getattr(exc, "code", "invalid_action"),
                                                 "message": str(exc)})

    @staticmethod
    def _engine_action(engine: GameEngine, pid: str, action: str, data: dict) -> None:
        required = {
            "bid": (("score", int),), "play_cards": (("card_ids", list),),
            "propose_vote": (("target_player_id", str), ("verdict", str)),
            "cast_vote": (("vote_id", str), ("decision", str)),
            "cancel_vote": (("vote_id", str),),
        }
        for key, kind in required.get(action, ()):
            if type(data[key]) is not kind:
                raise ValueError(f"{key} has an invalid type")
        if action == "bid":
            engine.bid(pid, data["score"])
        elif action == "play_cards":
            if any(not isinstance(c, str) for c in data["card_ids"]):
                raise ValueError("card_ids must contain strings")
            engine.play_cards(pid, data["card_ids"])
        elif action == "pass_turn":
            engine.pass_turn(pid)
        elif action == "draw_card":
            engine.draw_card(pid, data.get("count", 1))
        elif action == "deal_round":
            engine.deal_round(pid)
        elif action == "clear_table":
            engine.clear_table(pid)
        elif action == "toggle_reveal_hand":
            revealed = data.get("revealed")
            if revealed is not None and type(revealed) is not bool:
                raise ValueError("revealed must be a boolean or null")
            engine.toggle_reveal_hand(pid, revealed)
        elif action == "propose_vote":
            reason = data.get("reason", "")
            if not isinstance(reason, str):
                raise ValueError("reason must be a string")
            engine.propose_vote(pid, data["target_player_id"], data["verdict"], reason)
        elif action == "cast_vote":
            engine.cast_vote(pid, data["vote_id"], data["decision"])
        elif action == "cancel_vote":
            engine.cancel_vote(pid, data["vote_id"])
        else:
            raise ValueError("Unknown message type")

    async def refresh_pack_for_rooms(self, pack_id: str) -> None:
        for room in list(self.rooms.values()):
            async with room.lock:
                if any(p.card_face_pack_id == pack_id for p in room.players):
                    try:
                        self.db.get_card_face_pack(pack_id)
                    except KeyError:
                        for p in room.players:
                            if p.card_face_pack_id == pack_id:
                                p.card_face_pack_id = "base"
                                room.engine._player(p.player_id).card_face_pack_id = "base"
                    await self._broadcast_state(room)

    async def close(self) -> None:
        self.closing = True
        sockets = []
        for room in list(self.rooms.values()):
            async with room.lock:
                sockets.extend(room.sockets.values())
                for pid in list(room.sockets):
                    self._remove_socket(room, pid)
                for player in room.players:
                    player.connected = False
        # Removed senders are cancelled; existing replacement closes already
        # have deadlines. Drain them and close current sockets concurrently.
        tasks = list(self._tasks)
        await asyncio.gather(*tasks, *(self._close(ws) for ws in sockets), return_exceptions=True)
