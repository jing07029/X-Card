# X-Card Architecture & Protocol Specification

## 1. Overview
**X-Card** is a customizable online multiplayer playing-card platform (2–4 players per room) hosted locally on the user's PC, serving a responsive Web SPA today with a clean REST + WebSocket JSON protocol ready for future Android clients (Flutter/Kotlin).

### Core Pillars
1. **Standard 54-Card Playing Card Base & 15-Kind Custom Card Faces**
   - 54 cards: 4 suits (`spades`, `hearts`, `clubs`, `diamonds`) × 13 ranks (`A, 2, 3, 4, 5, 6, 7, 8, 9, 10, J, Q, K`) + `SJ` (Small Joker / 小王) + `BJ` (Big Joker / 大王).
   - **15 Card Kinds** for custom artwork upload: `["A","2","3","4","5","6","7","8","9","10","J","Q","K","SJ","BJ"]`.
   - **Corner Protection Guarantee**: Custom uploaded images are strictly rendered inside an inner safe artwork window (`inset` from top-left and bottom-right corners). High-contrast corner indices (rank + suit / joker badge) sit on opaque corner areas and are NEVER obscured by user images.
   - Repository ships with pre-bundled **Base Card Faces** (`static/assets/base_deck/*.svg`) for all 15 kinds plus card back (`back.svg`).
   - Players can create custom Card Face Packs, upload images for any subset or all 15 kinds (validated & converted via Pillow to WebP/PNG), preview them live with all suits, and equip a pack in rooms.

2. **Flexible Rule Engine (Auto + Manual Combinations)**
   - Rules are structured declarative JSON documents (`RuleDefinition`), independently configurable across:
     - **Setup**: `min_players` (2–4), `max_players` (2–4, capped at 4), `deck_count` (1–2), `include_jokers` (bool), `rank_order` (list of 15 kinds from lowest to highest).
     - **Dealing Mode (`dealing.mode`)**:
       - `auto_deal`: server deals `initial_hand_size` cards to each player and reserves `bottom_cards_count` (e.g. 3 for Dou Dizhu); remaining cards form the draw pile.
       - `manual_draw`: players draw cards manually via `draw_card` action (starting from `initial_hand_size`, e.g. 0 or any small number), with optional `host_deal_round` (deal 1 card to all active players), `draw_limit_per_turn` (`null` = unlimited), `allow_draw_anytime` (bool), and `reshuffle_discard_when_empty` (bool).
     - **Judging Mode (`judging.mode`)**:
       - `auto_judge`: server validates played cards against enabled `allowed_patterns` & comparison rules, manages turns/bidding (`bidding.enabled`), and automatically evaluates `win_condition` (`team_empty_hand`, `empty_hand`, `last_standing`).
       - `manual_judge`: server does NOT enforce card pattern restrictions or auto-win/elimination. Players can freely play any selected cards to the table, pass, draw (if deck non-empty), discard/clear table, or reveal hand. Instead, the UI provides a **表决键 (Vote Button)**:
         - Any seated player may start a vote targeting a specific player (`target_player_id`) with `verdict` = `"win"` (获胜) or `"eliminate"` (淘汰).
         - **Unanimous Other-Players Rule**: Every seated player in the match EXCEPT `target_player_id` is an eligible voter (must be at least 1 eligible voter). If ALL eligible voters vote `"agree"`, the target player immediately wins (ending the round with that player as winner) or is eliminated (marked `eliminated: true`, unable to play/draw further, round continues until a winner is voted or players restart). If ANY eligible voter votes `"disagree"`, the vote immediately fails and clears. The proposer automatically counts as `"agree"` if the proposer is not the target (if someone proposes a vote on themselves, they are excluded from voters and wait for all other players to agree).
   - **Pre-bundled Official Rule Presets** (`presets/rules/`):
     - `doudizhu.json`: Full authentic 3-player 斗地主 (54 cards, 17+3 deal, 0/1/2/3 point Landlord bidding, all 14 Dou Dizhu patterns including Bomb & Rocket, Landlord vs Peasants team win, bomb/rocket multiplier tracking).
     - `free_sandbox.json`: 2–4 player 自由桌面（人工摸牌 + 人工判定）with Vote button for Win/Eliminate.
     - `run_fast.json`: 2–4 player 极速出牌 (auto deal, auto judge, singles/pairs/triples/straights/bombs, first to empty hand wins).

3. **Rule Community (规则社区)**
   - Persisted in SQLite (`data/xcard.db`), pre-seeded with official presets from `presets/rules/`.
   - Players can design rules visually or in JSON, validate them via API, and upload/publish them to the community with name, author, description, tags.
   - Community supports listing, searching, filtering (`dealing_mode`, `judging_mode`, `player_count`, `tag`), sorting (`newest`, `popular`, `downloads`), liking, downloading JSON, forking into editor, and one-click room creation.

4. **Multiplayer Rooms (Up to 4 Players, Room Code Join)**
   - Rooms are identified by a short room code (`4–8` uppercase alphanumeric characters, user-chosen or auto-generated).
   - Entering the same room code joins the same room (up to `min(4, rule.max_players)` players).
   - Server runs on local PC (`0.0.0.0:8000`) and reports LAN URLs (`/api/v1/server-info`) so players on the same network (PC or phone browsers) can join immediately.
   - Anti-cheat private state: WebSocket state snapshots are personalized per recipient. During play each player receives their own `hand`; opponents show only `hand_count` unless manually revealed with `hand_revealed`. On round finish, opponents' remaining hands follow `rule.judging.reveal_hands_on_finish`: `true` for the Dou Dizhu showdown, `false` for the private `free_sandbox` manual table (unrevealed hands stay hidden).
   - Reconnection supported via `player_id` + `player_token` stored in client `localStorage`.
   - Application lifecycle: `create_app()` exposes the database object at `app[api.DB]` immediately; SQLite opens and official presets load during startup via `cleanup_ctx`. Database operations require startup. Calling `await app.cleanup()` before startup is safe and opens no connection. `on_shutdown` closes WebSockets; cleanup closes SQLite after in-flight HTTP handlers drain. The launchers use `SafeAccessLogger`, which logs paths without credential-bearing query strings.

---

## 2. Directory Layout
```
D:\Code\X-Card\
├── ARCHITECTURE.md
├── README.md
├── pyproject.toml
├── requirements.txt
├── run.py                          # Server launcher (prints localhost + LAN IP URLs)
├── presets/
│   └── rules/
│       ├── doudizhu.json           # Pre-bundled Dou Dizhu rule
│       ├── free_sandbox.json       # Pre-bundled Manual Draw + Manual Vote rule
│       └── run_fast.json           # Pre-bundled 2-4p Auto Run Fast rule
├── xcard/
│   ├── __init__.py
│   ├── __main__.py
│   ├── config.py                   # Paths, limits, host/port config
│   ├── models/
│   │   ├── __init__.py
│   │   ├── cards.py                # Suit, Rank, Card, 15 CARD_KINDS, Deck builder
│   │   └── rules.py                # Pydantic RuleDefinition & sub-schemas
│   ├── engine/
│   │   ├── __init__.py
│   │   ├── patterns.py             # Complete Dou Dizhu + generic pattern recognition & comparison
│   │   └── game_engine.py          # GameSession state machine (bidding, auto/manual deal, auto/manual judge, voting)
│   ├── storage/
│   │   ├── __init__.py
│   │   ├── database.py             # SQLite store for community rules & card face packs
│   │   └── media.py                # Pillow-based image validation, resize/webp save, safe paths
│   └── server/
│       ├── __init__.py
│       ├── app.py                  # aiohttp Application factory, routes, static serving
│       ├── rooms.py                # RoomManager (rooms, seats, WS connections, broadcast)
│       └── api.py                  # REST endpoints (/api/v1/*) & WS handler (/ws/rooms/{code})
├── static/                         # Zero-build Web SPA (ES Modules)
│   ├── index.html
│   ├── manifest.json               # PWA metadata
│   ├── assets/
│   │   └── base_deck/              # Pre-bundled base card faces for all 15 kinds + back.svg
│   ├── css/
│   │   └── styles.css
│   └── js/
│       ├── main.js                 # App shell, router/tabs, state store
│       ├── api.js                  # REST + WebSocket client (clean, Android-equivalent contract)
│       ├── card-renderer.js        # Corner-safe card rendering (base deck + 15-kind custom images)
│       ├── table-view.js           # Lobby + 4-seat Game Table + Bidding + Manual Draw + Vote Modal
│       ├── card-studio.js          # 15-kind custom image upload & live corner-clarity preview
│       ├── rule-editor.js          # Visual Rule Builder + JSON editor + upload to community
│       └── community-view.js       # Browse, search, filter, like, fork, create room from community rules
├── scripts/
│   └── generate_base_deck.py       # Reproducible generator for static/assets/base_deck/*.svg
└── tests/
    ├── test_cards_and_patterns.py
    ├── test_engine_doudizhu.py
    ├── test_engine_manual_vote.py
    ├── test_storage_and_media.py
    └── test_server_integration.py
```

---

## 3. REST API Contract (`/api/v1`)
All JSON responses use UTF-8. Errors return `{"error": "<message>", "code": "<error_code>"}` with appropriate HTTP status codes (`400`, `403`, `404`, `409`, `413`).

### Upgrade Milestone A backend extensions

- Rules include `timing` (`enabled=false` for custom rules that omit it,
  `turn_seconds=30`, `bid_seconds=15`, `timeout_action="auto_pass_or_play"`,
  `locked=false`). Official preset timers are locked metadata for editors;
  Dou Dizhu uses 25/15 seconds, Run Fast 20/15, and sandbox timing is disabled.
  The synchronous engine applies timeout policy; `RoomManager` owns cancellable,
  generation-checked tasks under the room lock. Only actions that end/change a
  turn reset the deadline. Snapshots include Unix `server_now`,
  `turn_deadline_at`, and `turn_duration_seconds` (null when inactive).
  `notify_only` sends one notice and clears the timer. A mandatory lead under
  `auto_pass` also notifies once, retaining the legal turn.
- `POST /api/v1/profiles` creates a persistent public profile and returns a secret
  `profile_token` once. `GET /api/v1/profiles/{profile_id}` returns public fields
  and stats only. `PUT` updates nickname, bio (160 characters), title (24), preset
  avatar or null, and favorite pack; it requires `X-Profile-Token` (or a
  `profile_token` JSON field). Only SHA-256 token hashes are stored.
  `POST`/`DELETE /api/v1/profiles/{profile_id}/avatar` require the token header;
  uploads are bounded at 5 MB, oriented and center-cropped to 256×256 WebP.
  Versioned `/uploads/avatars/{filename}` files have immutable caching and
  strictly validated paths. Replacements and removals clean up owned media.
- Room creation/join accept optional `profile_id`; player snapshots include
  `profile_id`, `avatar_url`, and `title`. Profile edits refresh active room
  snapshots. Finishing via play, vote, or timeout records each linked player's
  result once per round, with a 20-match history and computed win rate.
  Community publication accepts `author_profile_id` with token-header
  authentication; its nullable SQLite migration enables `rules_published` counts.
- Server info retains `host`, `port`, `urls` and adds `local_urls`, `lan_urls`,
  `vpn_mesh_urls`, `public_url`, `tunnel`, and `virtual_nics_filtered`.
  LAN advertisements exclude virtual adapter names, loopback, APIPA and
  198.18.0.0/15 TUN addresses. CGNAT/Tailscale and ZeroTier addresses are mesh URLs.
  Public origin priority is explicit config, live tunnel, then forwarded headers.
  Forwarded origins describe share links only; they confer no authentication.
  Explicit bind hosts retain their original advertised URL behavior.
- Both launchers accept `--public-url`/`XCARD_PUBLIC_URL` and
  `--tunnel off|auto|cloudflared|localhost.run`/`XCARD_TUNNEL` (default off).
  Auto prefers cloudflared, then OpenSSH. Public tunnels always forward to
  `127.0.0.1:<port>` and are owned by an application cleanup context. Cloudflared
  retries once with HTTP/2 after its first process exits; startup errors appear
  in server info without preventing local play. No tunnel runs during unit tests.

- `GET /api/v1/health` -> `{"status": "ok", "version": "0.1.0"}`
- `GET /api/v1/server-info` -> `{"host": "...", "port": 8000, "urls": ["http://localhost:8000", "http://<lan-ip>:8000"]}`
- `GET /api/v1/cards/kinds` -> metadata for all 15 card kinds + base asset URLs
- **Card Face Packs**:
  - `GET /api/v1/card-faces` -> list of packs (including virtual built-in `"base"` pack + user-created packs)
  - `POST /api/v1/card-faces` -> create pack `{"name": "...", "author": "..."}` -> `201` pack object
  - `GET /api/v1/card-faces/{pack_id}` -> single pack detail with `faces: { "<kind>": "/uploads/card_faces/..." }`
  - `POST /api/v1/card-faces/{pack_id}/faces/{card_kind}` -> multipart upload (`file`) for one of the 15 card kinds; validated via Pillow, saved as WebP; returns updated pack
  - `DELETE /api/v1/card-faces/{pack_id}/faces/{card_kind}` -> remove custom image for that kind (falls back to base)
  - `DELETE /api/v1/card-faces/{pack_id}` -> delete custom pack (cannot delete `"base"`)
- **Rule Community & Validation**:
  - `POST /api/v1/rules/validate` -> validate a `RuleDefinition` payload; returns `{"valid": true, "normalized": {...}}` or `400` with detailed errors
  - `GET /api/v1/community/rules` -> query params `q`, `dealing_mode`, `judging_mode`, `players`, `tag`, `sort` (`newest|popular|downloads`) -> `{"items": [...], "total": N}`
  - `GET /api/v1/community/rules/{rule_id}` -> full rule entry including `rule_definition`
  - `POST /api/v1/community/rules` -> publish custom rule `{"name", "author", "description", "tags", "rule_definition"}` -> `201`
  - `POST /api/v1/community/rules/{rule_id}/like` -> increment likes -> `{"id", "likes"}`
  - `POST /api/v1/community/rules/{rule_id}/download` -> increment downloads & return rule JSON
- **Rooms**:
  - `GET /api/v1/rooms` -> list active rooms (code, rule_name, player_count, max_players, phase)
  - `POST /api/v1/rooms` -> `{"room_code"?: "ABC123", "nickname": "...", "rule_id"?: "...", "rule_definition"?: {...}, "card_face_pack_id"?: "base"}` -> `201` `{"room_code", "player_id", "player_token", "room": <snapshot>}`
  - `POST /api/v1/rooms/{room_code}/join` -> `{"nickname": "...", "player_id"?: "...", "player_token"?: "...", "card_face_pack_id"?: "base"}` -> `200` `{"room_code", "player_id", "player_token", "room": <snapshot>}`
  - `GET /api/v1/rooms/{room_code}` -> public room summary

---

## 4. WebSocket Protocol (`/ws/rooms/{room_code}?player_id=...&token=...`)
### Client -> Server Messages
- `{"type": "ping"}`
- `{"type": "set_ready", "ready": true|false}`
- `{"type": "set_card_face_pack", "pack_id": "..."}`
- `{"type": "update_rule", "rule_id"?: "...", "rule_definition"?: {...}}` (host only, lobby phase)
- `{"type": "start_game"}` (host only, when `min_players <= players <= max_players` and all non-host players ready or host starts)
- `{"type": "restart_game"}` (host only, finished or in-game reset to lobby / new round)
- `{"type": "bid", "score": 0|1|2|3}` (during `bidding` phase)
- `{"type": "play_cards", "card_ids": ["..."]}`
- `{"type": "pass_turn"}`
- `{"type": "draw_card", "count": 1}` (manual draw mode or when rule allows drawing)
- `{"type": "deal_round"}` (host action in manual draw mode: deal 1 card from deck to every active non-eliminated player)
- `{"type": "clear_table"}` (manual mode: clear center table pile into discard pile & let next/any player lead)
- `{"type": "toggle_reveal_hand", "revealed": true|false}` (manual mode: optionally reveal own hand to table)
- `{"type": "propose_vote", "target_player_id": "...", "verdict": "win"|"eliminate", "reason"?: "..."}` (manual judge mode)
- `{"type": "cast_vote", "vote_id": "...", "decision": "agree"|"disagree"}` (manual judge mode)
- `{"type": "cancel_vote", "vote_id": "..."}` (proposer or host)
- `{"type": "chat", "text": "..."}`
- `{"type": "leave_room"}`

### Server -> Client Messages
- `{"type": "room_state", "state": <personalized RoomSnapshot>}` (sent on connect and after every state change)
- `{"type": "chat_message", "message": {"id", "player_id", "nickname", "text", "timestamp"}}`
- `{"type": "event", "event": {"kind": "...", "message": "...", "data": {...}, "timestamp"}}`
- `{"type": "error", "code": "...", "message": "..."}`
- `{"type": "pong"}`
