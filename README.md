# X-Card — Phase 1

Python 3.11+ card models, declarative rules, a pure game engine, SQLite storage,
safe image uploads, and reproducible SVG artwork. See [ARCHITECTURE.md](ARCHITECTURE.md)
for the later HTTP/WebSocket and frontend contracts. Those layers are not part
of Phase 1.

```powershell
python -m pip install -r requirements.txt
python scripts/generate_base_deck.py
python -m pytest -v
```

Run these commands from the repository root. `pip install -e .` also installs
the `xcard` package for development. Importing it does not create files or start
services. Paths in `xcard.config` are relative to this checkout; runtime data
belongs in `data/`.

```python
from xcard.config import PRESETS_DIR
from xcard.engine.game_engine import GameEngine
from xcard.models.rules import RuleDefinition

rule = RuleDefinition.model_validate_json(
    (PRESETS_DIR / "doudizhu.json").read_text(encoding="utf-8")
)
game = GameEngine(rule)
for player_id in ("alice", "bob", "carol"):
    game.add_player(player_id, player_id.title())
game.start_game("alice")
game.bid(game.state.current_turn_player_id, 3)
snapshot = game.to_snapshot("alice")
```

The first seated player is the default host. Actions reject invalid state with
`GameError`, a `ValueError` subclass. A network adapter must authenticate the ID
it passes to the engine. `to_snapshot(None)` is the public spectator view;
`to_snapshot(player_id)` includes that player's hand. Never serialize `state`
directly for clients. `restart_game(host_id)` returns the table to the lobby.
An injected `random.Random` makes shuffling and bidding reproducible in tests.

Manual draws default to enabled in `manual_draw` mode and disabled in
`auto_deal` mode; custom rules can override `dealing.allow_manual_draw`.
`allow_draw_anytime=false` restricts drawing to the current turn even in
manual free play. Out-of-turn free plays and passes preserve that turn and
its draw budget. Finished rounds reveal hands and bottom cards only when
`judging.reveal_hands_on_finish` is enabled (disabled in the sandbox);
own hands and explicitly revealed cards remain visible.

Rank orders run from low to high. Pattern `length` counts all cards, including
wings. Single wings may share ranks; pair wings require distinct ranks. Wings
cannot reuse a core rank. Pure airplanes take precedence over winged parses;
otherwise the highest valid consecutive core is used. Bombs contain exactly
four cards, including in a two-deck game. `any` is a fallback after enabled
specific patterns. Hints preserve bombs and rockets when an ordinary response
is available. Under `last_standing`, emptying a hand retires that player; the
final remaining active player wins.

Manual judging never automatically declares a winner or eliminates a player.
Votes include **every seated player except the target**, including eliminated
players. The proposer auto-agrees only when eligible. A two-player nomination
of the other player therefore resolves immediately. Any disagreement rejects
the vote; eligible voters may change their decision while it is open.

`Database(path)` is a context manager. Its community query method returns
`{"items": [...], "total": n}` and supports search, modes, player count, exact
tags, pagination, and newest/popular/download sorts. Official seeding preserves
engagement counters. The virtual `base` artwork pack is immutable. Media helpers
operate on an explicitly supplied card-face upload root. Use
`save_pack_card_face(db, pack_id, card_kind, raw_bytes, uploads_root)` and
`remove_pack_card_face(db, pack_id, card_kind, uploads_root)` to coordinate media
with database updates: saves create unique versioned files, DB failures keep
the previous face intact, and replaced media is deleted after commit.
Face-pack changes use SQLite write transactions across database connections.
Low-level `delete_card_face_image(..., url=saved_url)` deletes one version;
omitting `url` addresses a legacy unversioned file. Animated uploads use
their first frame. Exhausted draws return as many cards as remain (possibly
none), reshuffling only the discard pile when enabled. Host `deal_round` deals
one available card per active seat, independently of individual draw limits.
An eliminated host retains this dealing authority.

The 240 × 320 SVGs are inner-window illustrations. The future card renderer
must place rank/suit corner indices on separate opaque protected areas.
