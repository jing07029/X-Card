# X-Card

可自定义牌面与规则的本机 / 局域网多人纸牌平台。Phase 1（模型、规则引擎与存储）、Phase 2（REST / WebSocket 服务端）、Phase 3（响应式网页客户端）均已完成，无需前端构建即可运行。

A customizable multiplayer card platform for localhost and LAN play. All three phases are complete: Phase 1 models, rules engine and storage; Phase 2 REST / WebSocket server; Phase 3 responsive web client. No frontend build step is required.

## 功能亮点 / Highlights

### 中文

- **54 张标准牌 + 15 种牌面自定义上传**：`A..K、小王、大王`，同点数共享图片；牌面工作室支持预览与装备套装。**角落识别防遮挡安全画框**将图片限制在内框，点数、花色和大小王标识始终清晰。内置基础牌组位于 [`static/assets/base_deck/`](static/assets/base_deck/)，未上传的牌面自动使用基础图片。
- **自由自定义规则**：独立组合「自动发牌 / 人工摸牌」×「自动判定 / 人工判定」，通过可视化编辑器或 JSON 调整规则。人工判定提供**表决键：除被表决者外全员同意即获胜 / 淘汰**；任一人反对即否决。预置**经典斗地主**（3 人、叫分、地主 / 农民阵营）、**自由桌游沙盒**（人工摸牌 + 人工判定）和**极速跑得快**（自动发牌 + 自动判定）。
- **规则社区**：在当前服务器上校验、发布、搜索筛选、点赞、下载 JSON、改编规则，并一键开房。
- **至多 4 人局域网 / 本机联机**：按规则支持 2–4 人，输入同一房间号加入；支持断线重连、聊天和私有手牌防作弊隔离。服务器只向玩家发送其有权查看的手牌，公开亮牌和结束时展示按规则处理。
- **未来安卓端扩展**：清晰的 `/api/v1` REST + `/ws/rooms/{room_code}` WebSocket JSON 协议，详见 [`ARCHITECTURE.md`](ARCHITECTURE.md)。当前可直接使用电脑或手机浏览器游玩。

### English

- **Standard 54-card deck with 15 customizable face kinds**: `A..K`, Small Joker and Big Joker. Upload, preview and equip face packs in Card Face Studio. A protected inner artwork window keeps high-contrast corner indices readable. Built-in artwork lives in [`static/assets/base_deck/`](static/assets/base_deck/), with automatic fallback for missing custom faces.
- **Flexible rules**: independently combine automatic dealing / manual drawing with automatic / manual judging using the visual editor or JSON. In manual judging, the **Vote button awards a win or eliminates the target only when every other seated player agrees**; any disagreement rejects the vote. Presets include **Classic Dou Dizhu** (3 players, bidding and teams), **Free Tabletop Sandbox** (manual draw + manual judge), and **Run Fast** (auto deal + auto judge).
- **Rule community**: validate, publish, search, filter, like, download JSON, fork rules and create a room in one click on your server.
- **Localhost / LAN multiplayer for up to 4 players**: rules support 2–4 players joining the same room code, with reconnection, chat and private-hand isolation. The server sends only authorized hand information; explicit reveals and end-of-round visibility follow the rules.
- **Ready for future Android clients**: documented `/api/v1` REST and `/ws/rooms/{room_code}` WebSocket JSON protocols in [`ARCHITECTURE.md`](ARCHITECTURE.md). Desktop and phone browsers are supported today.

## 快速开始 / Quick start

需要 Python **3.11+**。在仓库根目录运行 / Requires Python **3.11+**. Run from the repository root:

```sh
pip install -r requirements.txt
python run.py
```

浏览器打开 **http://localhost:8000**。默认监听 `0.0.0.0:8000`，终端会打印本机与局域网访问地址。基础牌组已随仓库提供，无需生成即可开始。

Open **http://localhost:8000**. The default listener is `0.0.0.0:8000`; the terminal prints localhost and LAN URLs. The base deck is bundled and ready to use.

指定监听地址和端口 / Choose the listening address and port:

```sh
# 仅本机 / Localhost only
python run.py --host 127.0.0.1 --port 8000

# 局域网共享，可更换端口 / LAN sharing with a custom port
python run.py --host 0.0.0.0 --port 8080
```

**局域网联机**：所有设备连接同一局域网，允许 Python 通过系统防火墙的专用网络访问。房主启动服务并创建房间，将终端打印的局域网地址（如 `http://192.168.1.10:8000`）和房间号分享给其他玩家；其他设备打开该地址并输入同一房间号。使用自定义端口时分享对应端口的地址。

**LAN play**: connect devices to the same LAN and allow Python through the system firewall on the private network. Start one server, create a room, and share its printed LAN URL (for example `http://192.168.1.10:8000`) and room code. Other players open that URL and enter the same code. Use the configured port in the shared URL.

运行时会在 `data/` 保存 SQLite 数据库和上传牌面；规则与牌面持久化，活动房间保存在内存中，重启服务器后需重新开房。

Runtime storage is created under `data/` for SQLite and uploaded artwork. Rules and face packs persist; active rooms are held in memory and must be recreated after a server restart.

## 测试 / Tests

```sh
python -m pytest -v
node scripts/test-frontend.mjs
```

Python 测试覆盖牌组、牌型、规则引擎、存储、媒体、HTTP / WebSocket 与前端接口回归；配置将警告视为错误。前端回归脚本需要 Node.js，无需 npm 安装依赖。

Python tests cover cards, patterns, the engine, storage, media, HTTP / WebSocket and frontend API regressions; warnings are treated as errors. The frontend regression script requires Node.js and has no npm dependencies.

## 仓库结构 / Repository structure

| 路径 / Path | 内容 / Contents |
| --- | --- |
| `run.py`, `xcard/__main__.py` | 服务启动与 CLI / Server launcher and CLI |
| `xcard/models/`, `xcard/engine/` | 牌组、规则定义、牌型与对局状态机 / Cards, rule schemas, patterns and game state machine |
| `xcard/storage/` | SQLite 社区、套装与图片处理 / SQLite community, face packs and image processing |
| `xcard/server/` | REST、WebSocket、房间与私有快照 / REST, WebSocket, rooms and private snapshots |
| `presets/rules/` | 三套内置规则 JSON / Three bundled rule presets |
| `static/` | 无构建网页客户端：牌桌、牌面工作室、规则编辑器、社区 / Zero-build web client: table, studio, rule editor and community |
| `static/assets/base_deck/` | 15 种基础牌面与牌背 SVG / 15 base face kinds and card-back SVGs |
| `scripts/` | 基础牌组生成器与前端回归检查 / Base deck generator and frontend regression checks |
| `tests/` | Python 自动化测试 / Python automated tests |
| `ARCHITECTURE.md` | 架构与 REST / WebSocket 协议 / Architecture and REST / WebSocket contracts |
| `data/` | 首次运行创建的数据库与上传文件 / Database and uploads created at runtime |
