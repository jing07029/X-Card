# X-Card

可自定义牌面与规则的本机 / 局域网多人纸牌平台。Phase 1（模型、规则引擎与存储）、Phase 2（REST / WebSocket 服务端）、Phase 3（响应式网页客户端）均已完成，无需前端构建即可运行。

A customizable multiplayer card platform for localhost and LAN play. All three phases are complete: Phase 1 models, rules engine and storage; Phase 2 REST / WebSocket server; Phase 3 responsive web client. No frontend build step is required.

## 功能亮点 / Highlights

### 中文

- **54 张标准牌 + 15 种牌面自定义上传**：`A..K、小王、大王`，同点数共享图片；牌面工作室支持预览与装备套装。全幅立绘的左上和右下角逐渐淡化，方便辨认点数和花色。可直接装备两套只读官方牌面「[经典皇家牌面](static/assets/base_deck/)」和「[Gemini 星空猫娘](static/assets/gemini_starry_catgirl/)」。新建自定义卡面包后可逐张上传，未替换的牌面沿用基础图片。
- **自由自定义规则**：独立组合「自动发牌 / 人工摸牌」×「自动判定 / 人工判定」，通过可视化编辑器或 JSON 调整规则。人工判定提供**表决键：除被表决者外全员同意即获胜 / 淘汰**；任一人反对即否决。预置**经典斗地主**（3 人、叫分、地主 / 农民阵营）、**自由桌游沙盒**（人工摸牌 + 人工判定）和**极速跑得快**（自动发牌 + 自动判定）。
- **规则社区**：在当前服务器上校验、发布、搜索筛选、点赞、下载 JSON、改编规则，并一键开房。
- **至多 4 人局域网 / 本机联机**：按规则支持 2–4 人，输入同一房间号加入；支持断线重连、聊天和私有手牌防作弊隔离。服务器只向玩家发送其有权查看的手牌，公开亮牌和结束时展示按规则处理。
- **滑选牌与智能识别**：横向拖动即可连续选牌，快速拖出手牌边界也会覆盖完整范围；智能拖选能从扫过的牌中提取顺子、连对等合法牌型，并优先寻找能压过桌面的组合。实时牌型预览 pill 显示合法性、牌型与当前能否出牌。手牌区可随时切换「滑选牌 / 滚动手牌」，也提供左右快速滚动按钮及拖选时的边缘自动滚动；人工判定模式保留原始选择。
- **倒计时与回合聚光灯**：Rule Editor 可编辑出牌 / 叫分倒计时及超时处理，JSON 输入保留原文与光标，点击「格式化 JSON」才主动排版。官方预设固定为 `doudizhu` 叫分 **15 秒** / 出牌 **25 秒**、`run_fast` 出牌 **20 秒**、`free_sandbox` **不限时**；导入或改编模板后可解锁编辑。回合聚光灯、圆环倒计时与进度条清楚标出当前行动者，并按服务器时钟校准。
- **个人主页（Player Home）**：自定义头像自动居中裁剪为 **256×256 WebP**，支持 6 款扑克牌预设头像、简介、称号和常用卡面包。自动累计对局 / 胜场 / 胜率，展示最近 **20 场**战绩及发布规则数；点击对手头像或昵称即可查看个人名片。浏览器持有 `X-Profile-Token` 身份凭证，`localStorage` 仅用于可选持久化，禁用存储时本页会话仍可使用；关闭页面后未持久化的身份可能无法找回。凭证失效时主页提供「重置并重建本机牌桌档案」：创建全新身份，**不继承旧档案战绩 / 统计，保留当前房间凭证**。头像或战绩刷新、保存失败均保留未保存的表单草稿，可点击「还原修改」恢复。
- **全球 / 异地联机**：支持 `--tunnel auto|cloudflared|localhost.run`、`--public-url` 与 `--trust-proxy`，显示隧道启动 / 运行 / 失败状态、提供方及错误；启动期间自动刷新，复制邀请链接前再次获取最新信息，优先使用 `public_url`。自动过滤 Clash/TUN **`198.18.0.0/15`** 和 APIPA **`169.254.0.0/16`** 虚拟网卡地址，同时单列 Tailscale / ZeroTier 异地组网 URL。
- **3D 实体纸牌**：升级立体厚度、阴影与亚麻纹理（linen finish），所有 **15 种牌面**的角标点数、花色与大小王标识均保留无遮挡区域；出牌动画预留边缘空间，保护卡角与阴影。
- **原生安卓客户端（Flutter）**：位于 [`mobile/`](mobile/)，与网页端共享同一套 `/api/v1` + `/ws/rooms/{room_code}` 协议，支持电脑浏览器与安卓真机无缝同桌联机。**纯局域网零配置联机**：电脑端内置 UDP `41975` 局域网广播发现，手机连同一 Wi-Fi 点开 App 即可自动发现并连接电脑主机（无需手输 IP），首页首屏直接输入 4–8 位房间号秒入座。保持一致的二次元偏简约风格、两对角 + 5 段丝滑淡化全铺满卡面（含内置「Gemini 星空猫娘」）、原生触控横滑智能选牌与震动反馈、相册上传卡面与头像、人工摸牌与全员表决。

### English

- **Standard 54-card deck with 15 customizable face kinds**: `A..K`, Small Joker and Big Joker. Upload, preview and equip face packs in Card Face Studio. A protected inner artwork window keeps high-contrast corner indices readable. Built-in artwork lives in [`static/assets/base_deck/`](static/assets/base_deck/), with automatic fallback for missing custom faces.
- **Flexible rules**: independently combine automatic dealing / manual drawing with automatic / manual judging using the visual editor or JSON. In manual judging, the **Vote button awards a win or eliminates the target only when every other seated player agrees**; any disagreement rejects the vote. Presets include **Classic Dou Dizhu** (3 players, bidding and teams), **Free Tabletop Sandbox** (manual draw + manual judge), and **Run Fast** (auto deal + auto judge).
- **Rule community**: validate, publish, search, filter, like, download JSON, fork rules and create a room in one click on your server.
- **Localhost / LAN multiplayer for up to 4 players**: rules support 2–4 players joining the same room code, with reconnection, chat and private-hand isolation. The server sends only authorized hand information; explicit reveals and end-of-round visibility follow the rules.
- **Drag selection and smart pattern recognition**: sweep across cards to select a complete range, including fast releases outside the hand. Smart selection extracts legal straights, consecutive pairs and other patterns, preferring a winning response to the table. A live pattern preview pill reports validity and whether the selection can be played. Switch between drag selection and hand scrolling at any time; left/right quick-scroll buttons and automatic edge scrolling remain available during selection. Manual judging preserves the swept cards exactly.
- **Editable timers and turn spotlight**: Rule Editor exposes turn / bid countdowns and timeout behavior. Raw JSON retains its text and caret while typing; use “格式化 JSON” to format explicitly. Official presets fix `doudizhu` at **15s bidding / 25s turns**, `run_fast` at **20s turns**, and `free_sandbox` at **unlimited**. Imported or forked templates unlock timer editing. A turn spotlight, circular countdown ring and progress bar identify the active player using the server clock.
- **Player Home (个人主页)**: upload an avatar automatically cropped to **256×256 WebP**, choose among **6 poker presets**, and edit a bio, title and favorite pack. Automatic match statistics include games, wins, win rate and the most recent **20 matches**, alongside published-rule counts. Click an opponent's avatar or nickname for their profile card. The browser holds the `X-Profile-Token` identity; `localStorage` provides optional persistence, with an in-memory fallback when storage is blocked. An unpersisted identity may be lost when the page closes. Authentication failures expose a one-click identity reset: it creates a **new identity without transferring the old statistics**, while **preserving active room credentials**. Unsaved form edits survive avatar/stat refreshes and failed saves; “还原修改” restores saved values.
- **Global / remote access**: use `--tunnel auto|cloudflared|localhost.run`, `--public-url` and `--trust-proxy`. The network panel displays live tunnel startup, running and failure states, provider and actionable errors. It polls during startup and refreshes before copying an invite, preferring `public_url`. Clash/TUN **`198.18.0.0/15`** and APIPA **`169.254.0.0/16`** virtual interfaces are filtered automatically; Tailscale / ZeroTier mesh URLs are listed separately.
- **3D physical playing cards**: depth, shadows and linen-finish surfaces give cards a physical appearance. Protected corner indices, suits and joker labels remain unobstructed across all **15 card kinds**, and entry animations reserve space for card corners and shadows.
- **Native Android Client (Flutter)**: lives in [`mobile/`](mobile/) and connects directly to `/api/v1` and `/ws/rooms/{room_code}` for seamless cross-play between desktop browsers and Android phones. **Zero-config LAN play**: the server responds to UDP `41975` LAN discovery probes so phones on the same Wi-Fi auto-connect on launch without typing any IP and jump straight into a table by entering a 4–8 character room code. Features the same Anime Minimalist light aesthetic, 2-corner + 5-stop silky-fade full-bleed card art (including built-in “Gemini 星空猫娘”), native horizontal touch drag-select with haptics, gallery uploads for card faces & avatars, and manual draw & unanimous voting.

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

# 如需关闭 UDP 41975 局域网自动发现广播 / Disable UDP 41975 LAN auto-discovery
python run.py --no-discovery
```

**局域网联机**：所有设备连接同一局域网，允许 Python 通过系统防火墙的专用网络访问。房主启动服务并创建房间，将终端打印的局域网地址（如 `http://192.168.1.10:8000`）和房间号分享给其他玩家；其他设备打开该地址并输入同一房间号。使用自定义端口时分享对应端口的地址。

**LAN play**: connect devices to the same LAN and allow Python through the system firewall on the private network. Start one server, create a room, and share its printed LAN URL (for example `http://192.168.1.10:8000`) and room code. Other players open that URL and enter the same code. Use the configured port in the shared URL.

**公网 / 异地联机 / Global and remote play**:

```sh
# 自动选择 cloudflared 或 localhost.run / Automatically choose a tunnel provider
python run.py --tunnel auto
python run.py --tunnel cloudflared
python run.py --tunnel localhost.run

# 使用自己的公网域名 / Use your public origin
python run.py --public-url https://cards.example.com

# 位于可信反向代理之后时 / When behind a trusted reverse proxy
python run.py --public-url https://cards.example.com --trust-proxy
```

等待网络面板显示「公网隧道运行中」后，复制大厅邀请链接发给朋友；启动失败时面板会显示原因。`cloudflared` 模式需要可用的 cloudflared 程序，`localhost.run` 使用 SSH。也可共享面板列出的 Tailscale / ZeroTier 地址，参与者需加入同一个异地组网。仅在由你控制并过滤转发请求头的反向代理后启用 `--trust-proxy`。

Wait for “公网隧道运行中” in the network panel, then share the lobby invitation link. Startup failures show their cause. The `cloudflared` provider requires the cloudflared executable; `localhost.run` uses SSH. Alternatively, share a listed Tailscale / ZeroTier address with players on the same mesh network. Enable `--trust-proxy` only behind a reverse proxy you control that filters forwarded headers.

运行时会在 `data/` 保存 SQLite 数据库和上传牌面；规则与牌面持久化，活动房间保存在内存中，重启服务器后需重新开房。

Runtime storage is created under `data/` for SQLite and uploaded artwork. Rules and face packs persist; active rooms are held in memory and must be recreated after a server restart.

## 安卓客户端 / Android Client (`mobile/`)

在电脑启动 X-Card 服务端（`python run.py --host 0.0.0.0 --port 8000`）后，可使用 Flutter 编译并安装到安卓真机：

```sh
cd mobile
flutter pub get
flutter test
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

**纯局域网零配置游玩方式（类似手游体验）**：
1. **Wi-Fi 同局域网自动连接（推荐）**：电脑运行 `python run.py`（自动开启 UDP `41975` 局域网发现广播），手机连同一 Wi-Fi 后直接点开 X-Card，顶部亮起绿色「局域网」即自动连上电脑主机；首屏输入 4–8 位房间号点「立即加入房间」即可入座（若局域网多台电脑开房，会自动定位对应房间所在主机）。
2. **备用手动局域网地址 / USB 调试**：若路由器开启了 AP 隔离导致广播受限，可点击顶部「局域网」状态条展开「高级：手动填写局域网 IP（备用）」填入 `http://192.168.x.x:8000`；或 USB 调试时执行 `adb reverse tcp:8000 tcp:8000`。安卓客户端默认严格限制仅允许局域网 / 本机地址联机。

## 测试 / Tests

```sh
python -m pytest -v
node scripts/test-frontend.mjs
cd mobile && flutter analyze --no-pub && flutter test
```

Python 测试覆盖牌组、牌型、规则引擎、存储、媒体、HTTP / WebSocket 与前端接口回归；配置将警告视为错误。前端回归脚本需要 Node.js，无需 npm 安装依赖，包含 14 种牌型、`canBeat`、20 / 54 / 108 张智能拖选的低于 20ms 性能断言、越界拖选与滚动、头像白名单、内存身份凭证及认证恢复、草稿与异步顺序、服务器时钟和定时器清理、原始 JSON 保留以及实时隧道邀请链接。

Python tests cover cards, patterns, the engine, storage, media, HTTP / WebSocket and frontend API regressions; warnings are treated as errors. The dependency-free Node.js frontend suite covers all 14 patterns, `canBeat`, smart sweeps of 20 / 54 / 108 cards with a sub-20ms budget, out-of-bounds dragging and scrolling, avatar allowlists, in-memory identity and auth recovery, drafts and asynchronous ordering, server-clock countdown and ticker cleanup, raw JSON preservation, and live tunnel invitation links.

## 仓库结构 / Repository structure

| 路径 / Path | 内容 / Contents |
| --- | --- |
| `run.py`, `xcard/__main__.py` | 服务启动与 CLI / Server launcher and CLI |
| `xcard/models/`, `xcard/engine/` | 牌组、规则定义、牌型与对局状态机 / Cards, rule schemas, patterns and game state machine |
| `xcard/storage/` | SQLite 社区、套装与图片处理 / SQLite community, face packs and image processing |
| `xcard/server/` | REST、WebSocket、房间与私有快照 / REST, WebSocket, rooms and private snapshots |
| `presets/rules/` | 三套内置规则 JSON / Three bundled rule presets |
| `mobile/` | 原生 Flutter 安卓客户端（牌桌、卡面工坊、规则工坊、社区、主页） / Native Flutter Android client |
| `static/` | 无构建网页客户端：牌桌、牌面工作室、规则编辑器、社区、个人主页 / Zero-build web client: table, studio, rule editor, community and Player Home |
| `static/assets/base_deck/` | 15 种基础牌面与牌背 SVG / 15 base face kinds and card-back SVGs |
| `static/assets/gemini_starry_catgirl/` | 15 种官方「Gemini 星空猫娘」全铺满卡面 WebP / 15 official “Gemini Starry Catgirl” full-bleed card faces |
| `scripts/` | 基础牌组生成器与前端回归检查 / Base deck generator and frontend regression checks |
| `tests/` | Python 自动化测试 / Python automated tests |
| `ARCHITECTURE.md` | 架构与 REST / WebSocket 协议 / Architecture and REST / WebSocket contracts |
| `data/` | 首次运行创建的数据库与上传文件 / Database and uploads created at runtime |
