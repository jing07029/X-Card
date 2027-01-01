import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../engine/pattern_matcher.dart';
import '../models/card_model.dart';
import '../models/room_model.dart';
import '../models/rule_model.dart';
import '../services/app_state.dart';
import '../theme/xcard_theme.dart';
import '../widgets/countdown_ring.dart';
import '../widgets/player_avatar.dart';
import '../widgets/playing_card.dart';

const _phaseLabels = {
  'lobby': '等待入座',
  'bidding': '叫分阶段',
  'playing': '对局中',
  'finished': '已结算',
};

const _roleLabels = {
  'landlord': '地主',
  'peasant': '农民',
  'player': '玩家',
};

const _connLabels = {
  'connected': '已连接',
  'connecting': '连接中',
  'reconnecting': '重连中',
  'disconnected': '已断开',
  'rejected': '连接被拒',
};

class TableScreen extends StatefulWidget {
  final XCardAppState appState;
  final bool connectingServer;
  final String? serverError;
  final Future<bool?> Function()? onAutoDiscoverLan;
  final VoidCallback onOpenServerSwitcher;

  const TableScreen({
    super.key,
    required this.appState,
    required this.connectingServer,
    this.serverError,
    this.onAutoDiscoverLan,
    required this.onOpenServerSwitcher,
  });

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  final _nicknameController = TextEditingController();
  final _nicknameFocusNode = FocusNode();
  final _createCodeController = TextEditingController();
  final _joinCodeController = TextEditingController();
  final _lobbyChatController = TextEditingController();
  final _handScrollController = ScrollController();

  String? _selectedRuleId;
  bool _submitting = false;
  bool _refreshingRooms = false;
  bool _showOtherFaces = true;
  bool _ascendingHand = false;
  bool _dragSelectMode = true;
  Set<String> _dragPreviewIds = const {};
  String? _lastHandSignature;

  XCardAppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _nicknameController.text = app.nickname;
    app.addListener(_onAppStateChanged);
  }

  @override
  void didUpdateWidget(TableScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onAppStateChanged);
      widget.appState.addListener(_onAppStateChanged);
      _nicknameController.text = app.nickname;
    }
  }

  void _onAppStateChanged() {
    if (!mounted) return;
    if (_nicknameController.text != app.nickname &&
        !_nicknameFocusNode.hasFocus) {
      _nicknameController.text = app.nickname;
    }
    if (_selectedRuleId == null && app.rules.isNotEmpty) {
      final preferred = app.rules
          .where((r) => r.id == 'doudizhu')
          .firstOrNull;
      _selectedRuleId = preferred?.id ?? app.rules.first.id;
    }
    final room = app.roomState;
    final me = room?.players
        .where((p) => p.playerId == app.session?.playerId)
        .firstOrNull;
    final sig = room == null
        ? null
        : '${room.roomCode}:${room.matchId}:${room.phase}:${me?.hand?.map((c) => c.id).join(",") ?? ""}';
    if (sig != _lastHandSignature) {
      _lastHandSignature = sig;
      _dragPreviewIds = const {};
    }
    setState(() {});
  }

  @override
  void dispose() {
    app.removeListener(_onAppStateChanged);
    _nicknameController.dispose();
    _nicknameFocusNode.dispose();
    _createCodeController.dispose();
    _joinCodeController.dispose();
    _lobbyChatController.dispose();
    _handScrollController.dispose();
    super.dispose();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: isError ? XCardColors.danger : XCardColors.text,
            fontWeight: FontWeight.w600,
          ),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _runGuarded(Future<void> Function() action) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await action();
    } on Object catch (e) {
      _showSnack(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _sendAction(String type, [Map<String, dynamic> data = const {}]) {
    try {
      app.sendAction(type, data);
    } on Object catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  Future<void> _refreshRooms() async {
    if (_refreshingRooms) return;
    setState(() => _refreshingRooms = true);
    try {
      if (app.serverInfo == null) {
        final discover = widget.onAutoDiscoverLan ?? app.autoConnectLan;
        await discover();
      } else {
        await app.refreshRooms();
      }
    } on Object catch (e) {
      _showSnack('刷新局域网牌桌失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _refreshingRooms = false);
    }
  }

  void _copyText(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _showSnack('已复制$label：$text');
  }

  String _inviteUrl(String roomCode) {
    final info = app.serverInfo;
    final origin = (info != null && info.lanUrls.isNotEmpty)
        ? info.lanUrls.first
        : app.serverUrl;
    final base = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
    return '$base/?room=$roomCode';
  }

  Map<String, String> _facesForPlayer(RoomPlayer? player) {
    if (player == null) return const {};
    if (_showOtherFaces || player.playerId == app.session?.playerId) {
      return player.cardFaceFaces;
    }
    return const {};
  }

  bool _freePlay(RoomState room) =>
      room.rule.judging.mode == 'manual_judge' &&
      room.rule.judging.manualTurnFreePlay &&
      !room.rule.judging.turnEnforced;

  String? _activePlayerId(RoomState room) {
    if (room.phase == 'bidding') return room.biddingState?.currentBidderId;
    if (room.phase == 'playing') return room.currentTurnPlayerId;
    return null;
  }

  bool _canDraw(RoomState room, RoomPlayer? me) {
    if (me == null || room.phase != 'playing' || me.eliminated) return false;
    final d = room.rule.dealing;
    if (!d.allowManualDraw) return false;
    final mine = room.currentTurnPlayerId == me.playerId;
    if (!d.allowDrawAnytime && !mine) return false;
    if (d.mode == 'auto_deal' && !mine && !_freePlay(room)) return false;
    if (d.drawLimitPerTurn != null && me.drawsThisTurn >= d.drawLimitPerTurn!) {
      return false;
    }
    return room.drawPileCount > 0 ||
        (d.reshuffleDiscardWhenEmpty && room.discardPileCount > 0);
  }

  String _playerName(RoomState room, String? playerId) {
    if (playerId == null) return '玩家';
    return room.players
            .where((p) => p.playerId == playerId)
            .firstOrNull
            ?.nickname ??
        '玩家';
  }

  Future<void> _confirmLeaveRoom() async {
    final room = app.roomState;
    if (room == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('离开当前房间？'),
        content: Text(
          room.phase == 'lobby'
              ? '确定离开房间 #${room.roomCode} 吗？'
              : '对局仍在进行中，离开后座位会保留到本局结束，可随时重连回桌。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('离开'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      app.leaveRoom();
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = app.roomState;
    if (room == null) {
      return _buildEntryView(context);
    }
    final me = room.players
        .where((p) => p.playerId == app.session?.playerId)
        .firstOrNull;
    final isHost = me != null && room.hostPlayerId == me.playerId;
    if (room.phase == 'lobby') {
      return _buildWaitingLobby(context, room, me, isHost);
    }
    return _buildLiveTable(context, room, me, isHost);
  }

  // ===========================================================================
  // 1. ENTRY VIEW (Lobby Home)
  // ===========================================================================

  Widget _buildEntryView(BuildContext context) {
    final equippedPack = app.packs
        .where((p) => p.id == app.packId)
        .firstOrNull;
    final equippedFaces = equippedPack?.faces ?? const <String, String>{};
    final effectiveRuleId = app.rules.any((r) => r.id == _selectedRuleId)
        ? _selectedRuleId
        : (app.rules.where((r) => r.id == 'doudizhu').firstOrNull?.id ??
              app.rules.firstOrNull?.id);
    final saved = app.savedSession;
    final online = app.serverInfo != null && widget.serverError == null;

    return RefreshIndicator(
      onRefresh: _refreshRooms,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        children: [
          // Anime Minimalist Mobile-Game Hero Card (no raw IP clutter!)
          XCardPanel(
            gradient: XCardColors.arenaGradient,
            borderRadius: 20,
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const XCardEyebrow('X-CARD · LAN PARTY'),
                      const SizedBox(height: 6),
                      const Text(
                        '好朋友，来一局。',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: XCardColors.text,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '同 Wi-Fi 自动连接 · 输房间号秒入座 · 2–4 人自定义卡牌',
                        style: TextStyle(
                          fontSize: 12,
                          color: XCardColors.secondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          InkWell(
                            onTap: widget.onOpenServerSwitcher,
                            borderRadius: BorderRadius.circular(20),
                            child: XCardBadge(
                              widget.connectingServer
                                  ? '正在搜寻局域网…'
                                  : online
                                  ? '局域网已就绪'
                                  : '未发现主机',
                              tone: widget.connectingServer
                                  ? XBadgeTone.gold
                                  : online
                                  ? XBadgeTone.success
                                  : XBadgeTone.danger,
                              icon: widget.connectingServer
                                  ? Icons.radar_rounded
                                  : online
                                  ? Icons.wifi_rounded
                                  : Icons.wifi_off_rounded,
                              compact: true,
                            ),
                          ),
                          XCardBadge(
                            equippedPack?.name ?? '基础卡面',
                            tone: XBadgeTone.gold,
                            icon: Icons.auto_awesome_rounded,
                            compact: true,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 108,
                  height: 98,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Positioned(
                        left: 0,
                        top: 8,
                        child: Transform.rotate(
                          angle: -0.24,
                          child: CardBackWidget(
                            baseUrl: app.serverUrl,
                            width: 50,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 26,
                        top: 2,
                        child: Transform.rotate(
                          angle: -0.05,
                          child: PlayingCardWidget(
                            card: previewCard('Q', 'hearts'),
                            baseUrl: app.serverUrl,
                            facesMap: equippedFaces,
                            width: 54,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 52,
                        top: 8,
                        child: Transform.rotate(
                          angle: 0.18,
                          child: PlayingCardWidget(
                            card: previewCard('A', 'spades'),
                            baseUrl: app.serverUrl,
                            facesMap: equippedFaces,
                            width: 54,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Gentle LAN retry card ONLY when not yet connected
          if (!online && !widget.connectingServer) ...[
            const SizedBox(height: 12),
            XCardPanel(
              color: XCardColors.cream,
              borderColor: XCardColors.goldBorder,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.wifi_find_rounded,
                        color: XCardColors.amber,
                        size: 19,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '请确认电脑与手机连同一 Wi-Fi，且电脑已开启 X-Card',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: XCardColors.amber,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: XPrimaryButton(
                          label: '重新搜索局域网',
                          icon: Icons.radar_rounded,
                          compact: true,
                          expand: true,
                          onPressed: () {
                            final discover =
                                widget.onAutoDiscoverLan ?? app.autoConnectLan;
                            discover();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: widget.onOpenServerSwitcher,
                        child: const Text('手动设置'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          // Resume Saved Session Banner
          if (saved != null) ...[
            const SizedBox(height: 12),
            XCardPanel(
              color: XCardColors.cream,
              borderColor: XCardColors.goldBorder,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.replay_circle_filled_rounded,
                        color: XCardColors.amber,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '上次座位已保留 · 房间 #${saved.roomCode}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: XCardColors.amber,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: XPrimaryButton(
                          label: '重连回桌',
                          icon: Icons.login_rounded,
                          compact: true,
                          loading: _submitting,
                          onPressed: () =>
                              _runGuarded(() => app.resumeSavedSession()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: app.clearSavedSession,
                        child: const Text('忽略'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // HERO #1: Direct Room Code Entry (Mobile-Game Style, Above the Fold!)
          XCardPanel(
            borderColor: const Color(0xFFBAC8FA),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const XCardEyebrow('QUICK JOIN · 输入房间号直接开玩'),
                const SizedBox(height: 6),
                const Text(
                  '输入房间号进入牌桌',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: XCardColors.text,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _joinCodeController,
                  maxLength: 8,
                  textAlign: TextAlign.center,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 4,
                    color: XCardColors.accent,
                  ),
                  decoration: const InputDecoration(
                    hintText: '输入 4–8 位房间号',
                    hintStyle: TextStyle(
                      fontSize: 15,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w500,
                    ),
                    counterText: '',
                  ),
                  onChanged: (v) {
                    final upper = v.toUpperCase();
                    if (upper != v) {
                      _joinCodeController.value = TextEditingValue(
                        text: upper,
                        selection: TextSelection.collapsed(
                          offset: upper.length,
                        ),
                      );
                    }
                  },
                  onSubmitted: (_) => _submitJoin(),
                ),
                const SizedBox(height: 12),
                XPrimaryButton(
                  label: '立即加入房间',
                  icon: Icons.login_rounded,
                  expand: true,
                  loading: _submitting,
                  onPressed: _submitJoin,
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Quick Profile & Pack Bar
          XCardPanel(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PlayerAvatarWidget(
                      baseUrl: app.serverUrl,
                      avatarUrl: app.profile?.avatarUrl,
                      nickname: app.nickname.isEmpty ? '玩家' : app.nickname,
                      size: 44,
                      highlight: true,
                      onTap: () => showPlayerCardSheet(
                        context,
                        appState: app,
                        profileId: app.profile?.id,
                        fallbackNickname: app.nickname.isEmpty
                            ? '玩家'
                            : app.nickname,
                        fallbackAvatarUrl: app.profile?.avatarUrl,
                        fallbackTitle: app.profile?.title ?? '',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _nicknameController,
                        focusNode: _nicknameFocusNode,
                        maxLength: 24,
                        decoration: const InputDecoration(
                          labelText: '玩家昵称',
                          hintText: '输入牌桌昵称',
                          counterText: '',
                        ),
                        onChanged: app.setNickname,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('entry-pack-${app.packId}-${app.packs.length}'),
                        initialValue: app.packs.any((p) => p.id == app.packId)
                            ? app.packId
                            : (app.packs.firstOrNull?.id),
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '入座卡面套装',
                        ),
                        items: app.packs
                            .map(
                              (p) => DropdownMenuItem(
                                value: p.id,
                                child: Text(
                                  p.isBuiltin ? '${p.name} (官方)' : p.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) app.equipPack(v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    PlayingCardWidget(
                      card: previewCard('K', 'hearts'),
                      baseUrl: app.serverUrl,
                      facesMap: equippedFaces,
                      width: 40,
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // HERO #2: Create Room Card
          XCardPanel(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const XCardEyebrow('HOST TABLE · 创建局域网房间'),
                const SizedBox(height: 6),
                const Text(
                  '开一局新牌桌',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: XCardColors.text,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('entry-rule-$effectiveRuleId-${app.rules.length}'),
                  initialValue: effectiveRuleId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '选择玩法规则'),
                  items: app.rules
                      .map(
                        (r) => DropdownMenuItem(
                          value: r.id,
                          child: Text(
                            '${r.isOfficial ? "★ " : ""}${r.name} · ${r.minPlayers}-${r.maxPlayers}人 · ${timerLabel(r.ruleDefinition)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedRuleId = v),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _createCodeController,
                  maxLength: 8,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: '自定义房间号（可选）',
                    hintText: '留空自动生成 · 4–8 位字母或数字',
                    counterText: '',
                  ),
                  onChanged: (v) {
                    final upper = v.toUpperCase();
                    if (upper != v) {
                      _createCodeController.value = TextEditingValue(
                        text: upper,
                        selection: TextSelection.collapsed(offset: upper.length),
                      );
                    }
                  },
                ),
                const SizedBox(height: 14),
                XPrimaryButton(
                  label: '创建房间并入座',
                  icon: Icons.add_circle_outline_rounded,
                  expand: true,
                  loading: _submitting,
                  onPressed: () {
                    final code = _createCodeController.text.trim().toUpperCase();
                    final options = <String, dynamic>{
                      'rule_id': ?effectiveRuleId,
                      if (code.isNotEmpty) 'room_code': code,
                    };
                    _runGuarded(() async {
                      if (app.serverInfo == null) {
                        final discover =
                            widget.onAutoDiscoverLan ?? app.autoConnectLan;
                        final ok = await discover();
                        if (ok != true) {
                          throw StateError('未发现同一 Wi-Fi 下的电脑主机，请先在电脑启动 X-Card');
                        }
                      }
                      await app.createRoom(options);
                    });
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Open LAN Rooms List
          XCardPanel(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          XCardEyebrow('OPEN LAN TABLES'),
                          SizedBox(height: 4),
                          Text(
                            '当前 Wi-Fi 开放的牌桌',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: XCardColors.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _refreshingRooms ? null : _refreshRooms,
                      icon: _refreshingRooms
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('刷新'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (app.openRooms.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Center(
                      child: Text(
                        '还没有开放的牌桌，成为第一位房主吧。',
                        style: TextStyle(color: XCardColors.muted),
                      ),
                    ),
                  )
                else
                  ...app.openRooms.map(
                    (r) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: XCardColors.bg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: XCardColors.line),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      '#${r.roomCode}',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: XCardColors.accent,
                                        letterSpacing: 1,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        r.ruleName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    XCardBadge(
                                      _phaseLabels[r.phase] ?? r.phase,
                                      tone: r.phase == 'lobby'
                                          ? XBadgeTone.success
                                          : XBadgeTone.neutral,
                                      compact: true,
                                    ),
                                    XCardBadge(
                                      '${r.playerCount}/${r.maxPlayers} 人',
                                      tone: XBadgeTone.accent,
                                      compact: true,
                                    ),
                                    if (r.judgingMode == 'manual_judge')
                                      const XCardBadge(
                                        '人工表决',
                                        tone: XBadgeTone.gold,
                                        compact: true,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed:
                                r.phase != 'lobby' ||
                                    r.playerCount >= r.maxPlayers ||
                                    _submitting
                                ? null
                                : () => _runGuarded(
                                    () => app.joinRoom(r.roomCode),
                                  ),
                            child: const Text('加入'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _submitJoin() {
    final code = _joinCodeController.text.trim().toUpperCase();
    if (code.isEmpty) {
      _showSnack('请输入 4–8 位房间号', isError: true);
      return;
    }
    _runGuarded(() => app.quickJoinByCode(code));
  }

  // ===========================================================================
  // 2. WAITING LOBBY VIEW
  // ===========================================================================

  Widget _buildWaitingLobby(
    BuildContext context,
    RoomState room,
    RoomPlayer? me,
    bool isHost,
  ) {
    final need = math.max(0, room.minPlayers - room.players.length);
    final unready = room.players
        .where((p) => p.playerId != room.hostPlayerId && !p.ready)
        .length;
    final statusHint = need > 0
        ? '还需要至少 $need 名玩家入座'
        : unready > 0
        ? '等待其他 $unready 位玩家准备'
        : '全员已就绪，随时可以开局';

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      children: [
        _buildConnectionNotice(room),

        // Room Header & Invite Card
        XCardPanel(
          gradient: XCardColors.arenaGradient,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const XCardEyebrow('THE GATHERING · 等候入座'),
                        const SizedBox(height: 4),
                        Text(
                          room.ruleName,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: XCardColors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: XCardColors.sky),
                    ),
                    child: Text(
                      '#${room.roomCode}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2,
                        color: XCardColors.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  XCardBadge(
                    '${room.players.length}/${room.maxPlayers} 人 (最少 ${room.minPlayers} 人)',
                    tone: XBadgeTone.accent,
                    compact: true,
                  ),
                  XCardBadge(
                    timerLabel(room.rule),
                    tone: XBadgeTone.gold,
                    compact: true,
                  ),
                  XCardBadge(
                    room.rule.judging.mode == 'manual_judge'
                        ? '人工表决判定'
                        : '系统自动判定',
                    tone: room.rule.judging.mode == 'manual_judge'
                        ? XBadgeTone.gold
                        : XBadgeTone.neutral,
                    compact: true,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _copyText(room.roomCode, '房间号'),
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('复制房间号'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _copyText(_inviteUrl(room.roomCode), '局域网链接'),
                    icon: const Icon(Icons.link_rounded, size: 15),
                    label: const Text('复制局域网链接'),
                  ),
                  TextButton.icon(
                    onPressed: _confirmLeaveRoom,
                    icon: const Icon(
                      Icons.logout_rounded,
                      size: 16,
                      color: XCardColors.danger,
                    ),
                    label: const Text(
                      '离开房间',
                      style: TextStyle(color: XCardColors.danger),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // 2-4 Seats Grid
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: room.maxPlayers,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.08,
          ),
          itemBuilder: (ctx, index) {
            final p = room.players
                .where((item) => item.seatIndex == index)
                .firstOrNull;
            if (p == null) {
              return XCardPanel(
                color: const Color(0x99FFFFFF),
                borderColor: XCardColors.lineStrong,
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.person_add_alt_1_rounded,
                      size: 26,
                      color: XCardColors.muted,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '席位 0${index + 1}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: XCardColors.secondary,
                      ),
                    ),
                    const Text(
                      '等待朋友入座',
                      style: TextStyle(fontSize: 11.5, color: XCardColors.muted),
                    ),
                  ],
                ),
              );
            }
            final isMe = p.playerId == me?.playerId;
            final seatIsHost = p.playerId == room.hostPlayerId;
            return XCardPanel(
              borderColor: isMe ? XCardColors.sky : XCardColors.line,
              padding: const EdgeInsets.all(11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PlayerAvatarWidget(
                        baseUrl: app.serverUrl,
                        avatarUrl: p.avatarUrl,
                        nickname: p.nickname,
                        size: 36,
                        highlight: isMe,
                        onTap: () => showPlayerCardSheet(
                          context,
                          appState: app,
                          profileId: p.profileId,
                          fallbackNickname: p.nickname,
                          fallbackAvatarUrl: p.avatarUrl,
                          fallbackTitle: p.title,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${p.nickname}${isMe ? " · 你" : ""}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: p.connected
                                        ? XCardColors.mint
                                        : XCardColors.muted,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  p.connected ? '在线' : '离线',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: XCardColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      PlayingCardWidget(
                        card: previewCard('A', 'spades'),
                        baseUrl: app.serverUrl,
                        facesMap: p.cardFaceFaces,
                        width: 34,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                if (seatIsHost)
                                  const XCardBadge(
                                    '房主',
                                    tone: XBadgeTone.gold,
                                    compact: true,
                                  ),
                                XCardBadge(
                                  p.ready ? '已准备' : '未准备',
                                  tone: p.ready
                                      ? XBadgeTone.success
                                      : XBadgeTone.neutral,
                                  compact: true,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              p.cardFacePackName.isNotEmpty
                                  ? p.cardFacePackName
                                  : p.cardFacePackId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: XCardColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),

        const SizedBox(height: 12),

        // Host & Player Settings + Start / Ready CTA
        XCardPanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const XCardEyebrow('TABLE SETTINGS · 开局配置'),
              const SizedBox(height: 10),
              if (isHost && app.rules.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  key: ValueKey('lobby-rule-${room.ruleId}'),
                  initialValue: app.rules.any((r) => r.id == room.ruleId)
                      ? room.ruleId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '房主切换玩法'),
                  items: app.rules
                      .map(
                        (r) => DropdownMenuItem(
                          value: r.id,
                          child: Text(
                            '${r.name} (${r.minPlayers}-${r.maxPlayers}人)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null && v != room.ruleId) {
                      _sendAction('update_rule', {'rule_id': v});
                    }
                  },
                ),
                const SizedBox(height: 10),
              ] else if (room.rule.description.isNotEmpty) ...[
                Text(
                  room.rule.description,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: XCardColors.secondary,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (app.packs.isNotEmpty)
                DropdownButtonFormField<String>(
                  key: ValueKey('lobby-pack-${me?.cardFacePackId ?? app.packId}'),
                  initialValue: app.packs.any(
                    (p) => p.id == (me?.cardFacePackId ?? app.packId),
                  )
                      ? (me?.cardFacePackId ?? app.packId)
                      : app.packs.first.id,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '切换本局卡面'),
                  items: app.packs
                      .map(
                        (p) => DropdownMenuItem(
                          value: p.id,
                          child: Text(
                            p.isBuiltin ? '${p.name} (官方)' : p.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) app.equipPack(v);
                  },
                ),
              const SizedBox(height: 12),
              Text(
                statusHint,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: XCardColors.secondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              if (isHost)
                XPrimaryButton(
                  label: '开始游戏',
                  icon: Icons.play_arrow_rounded,
                  expand: true,
                  onPressed:
                      need > 0 ||
                          unready > 0 ||
                          app.connection != 'connected'
                      ? null
                      : () => _sendAction('start_game'),
                )
              else
                XPrimaryButton(
                  label: me?.ready == true ? '取消准备' : '准备入座 ✓',
                  icon: me?.ready == true
                      ? Icons.close_rounded
                      : Icons.check_circle_outline_rounded,
                  expand: true,
                  onPressed: app.connection != 'connected' || me == null
                      ? null
                      : () => _sendAction('set_ready', {'ready': !me.ready}),
                ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Lobby Chat Box
        XCardPanel(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '桌边聊聊',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (app.chatMessages.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '说声你好，好局从这里开始。',
                    style: TextStyle(fontSize: 12, color: XCardColors.muted),
                  ),
                )
              else
                ...app.chatMessages.reversed.take(5).toList().reversed.map(
                  (m) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${m.nickname}：',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: XCardColors.accent,
                            ),
                          ),
                          TextSpan(
                            text: m.text,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: XCardColors.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _lobbyChatController,
                      maxLength: 300,
                      decoration: const InputDecoration(
                        hintText: '和牌友说点什么…',
                        counterText: '',
                      ),
                      onSubmitted: (_) => _sendLobbyChat(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: app.connection == 'connected'
                        ? _sendLobbyChat
                        : null,
                    child: const Text('发送'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _sendLobbyChat() {
    if (app.connection != 'connected') return;
    final text = _lobbyChatController.text.trim();
    if (text.isEmpty) return;
    try {
      app.sendAction('chat', {'text': text});
      _lobbyChatController.clear();
    } on Object catch (e) {
      _showSnack(e.toString(), isError: true);
    }
  }

  // ===========================================================================
  // 3. LIVE GAME TABLE VIEW (Bidding / Playing / Finished)
  // ===========================================================================

  Widget _buildLiveTable(
    BuildContext context,
    RoomState room,
    RoomPlayer? me,
    bool isHost,
  ) {
    final manual = room.rule.judging.mode == 'manual_judge';
    final opponents = room.players
        .where((p) => p.playerId != me?.playerId)
        .toList()
      ..sort((a, b) => a.seatIndex.compareTo(b.seatIndex));
    if (me != null) {
      final idx = opponents.indexWhere((p) => p.seatIndex > me.seatIndex);
      if (idx > 0) {
        final tail = opponents.sublist(0, idx);
        opponents
          ..removeRange(0, idx)
          ..addAll(tail);
      }
    }

    return Column(
      children: [
        // Connection Notice when not connected
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: _buildConnectionNotice(room),
        ),

        // Compact Top HUD
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: XCardPanel(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            borderRadius: 14,
            child: Row(
              children: [
                InkWell(
                  onTap: () => _copyText(room.roomCode, '房间号'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '#${room.roomCode}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: XCardColors.accent,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(width: 3),
                      const Icon(
                        Icons.copy_rounded,
                        size: 12,
                        color: XCardColors.muted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    room.ruleName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (room.rule.bidding.enabled) ...[
                  XCardBadge(
                    '×${room.multiplier}',
                    tone: XBadgeTone.gold,
                    compact: true,
                  ),
                  const SizedBox(width: 6),
                ],
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '聊天与出牌记录',
                  onPressed: () => _openChatAndLogSheet(room),
                  icon: Badge(
                    isLabelVisible: app.chatMessages.isNotEmpty,
                    label: Text('${app.chatMessages.length}'),
                    child: const Icon(Icons.forum_outlined, size: 20),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '牌桌设置',
                  onPressed: () => _openTableSettingsSheet(room, isHost),
                  icon: const Icon(Icons.tune_rounded, size: 20),
                ),
              ],
            ),
          ),
        ),

        // Turn Spotlight Banner (isolated 250ms timer rebuilds)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: _buildTurnSpotlight(room, me),
        ),

        // Active Vote Banner (when unanimous vote is open)
        if (room.activeVote != null && room.activeVote!.status == 'open')
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: _buildActiveVoteBanner(room, room.activeVote!, me, isHost),
          ),

        // Round Finished Banner
        if (room.phase == 'finished')
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: _buildFinishedBanner(room, isHost),
          ),

        // Main Scrollable Arena (Opponents + Center Tabletop + Bidding)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: XCardColors.arenaGradient,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1E22305C),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(10),
                child: Column(
                  children: [
                    // Opponent Seats Row
                    if (opponents.isNotEmpty)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (int i = 0; i < opponents.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            Expanded(
                              child: _buildOpponentCard(
                                room,
                                opponents[i],
                                compact: opponents.length >= 3,
                              ),
                            ),
                          ],
                        ],
                      ),

                    const SizedBox(height: 10),

                    // Center Piles (Draw Pile + Bottom Cards)
                    _buildCenterPiles(room, me),

                    // Bidding Panel
                    if (room.phase == 'bidding' && room.biddingState != null) ...[
                      const SizedBox(height: 10),
                      _buildBiddingPanel(room, room.biddingState!, me),
                    ],

                    // Latest Table Plays Display
                    if (room.tablePlays.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _buildTablePlaysArea(room, me),
                    ] else if (room.phase == 'playing') ...[
                      const SizedBox(height: 14),
                      Text(
                        manual
                            ? '自由牌桌 · 可自由出牌、摸牌或发起表决'
                            : '新的一轮，等待领出牌',
                        style: const TextStyle(
                          fontSize: 12,
                          color: XCardColors.secondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),

        // Bottom Hand & Action Dock
        _buildHandDock(room, me, manual, isHost),
      ],
    );
  }

  Widget _buildConnectionNotice(RoomState room) {
    if (app.connection == 'connected') return const SizedBox.shrink();
    final isRejected = app.connection == 'rejected';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isRejected ? XCardColors.blush : XCardColors.cream,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isRejected ? XCardColors.dangerBorder : XCardColors.goldBorder,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isRejected ? Icons.error_outline_rounded : Icons.wifi_off_rounded,
            size: 16,
            color: isRejected ? XCardColors.danger : XCardColors.amber,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '连接状态：${_connLabels[app.connection] ?? app.connection}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isRejected ? XCardColors.danger : XCardColors.amber,
              ),
            ),
          ),
          if (app.connection == 'disconnected' && app.session != null)
            TextButton(
              onPressed: () => _runGuarded(() => app.resumeSavedSession()),
              child: const Text('重新连接'),
            ),
          if (isRejected)
            TextButton(
              onPressed: app.leaveRoom,
              child: const Text('返回入口'),
            ),
        ],
      ),
    );
  }

  Widget _buildTurnSpotlight(RoomState room, RoomPlayer? me) {
    final activeId = _activePlayerId(room);
    final isFree = _freePlay(room);
    final isMyTurn = !isFree && me != null && activeId == me.playerId;

    String headline;
    if (room.phase == 'finished') {
      headline = '✦ 本局已结算';
    } else if (isFree) {
      headline = '✦ 自由回合 · 随时出牌 / 摸牌 / 表决';
    } else if (room.phase == 'bidding') {
      headline = isMyTurn
          ? '轮到你叫地主！'
          : '等待 ${_playerName(room, activeId)} 叫分…';
    } else {
      headline = isMyTurn
          ? '轮到你出牌！'
          : '等待 ${_playerName(room, activeId)} 出牌…';
    }

    return LiveTurnTimerBuilder(
      appState: app,
      builder: (context, remaining, total) {
        final urgent = remaining != null && remaining <= 5;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: isMyTurn
                ? (urgent ? XCardColors.blush : XCardColors.ice)
                : Colors.white.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isMyTurn
                  ? (urgent ? XCardColors.coral : XCardColors.sky)
                  : XCardColors.line,
              width: isMyTurn ? 1.5 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    isMyTurn
                        ? Icons.flash_on_rounded
                        : Icons.hourglass_bottom_rounded,
                    size: 16,
                    color: isMyTurn
                        ? (urgent ? XCardColors.danger : XCardColors.accent)
                        : XCardColors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      headline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: isMyTurn
                            ? (urgent ? XCardColors.danger : XCardColors.accent)
                            : XCardColors.text,
                      ),
                    ),
                  ),
                  if (remaining != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${remaining}s',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: urgent
                            ? XCardColors.coral
                            : remaining <= 10
                            ? XCardColors.gold
                            : XCardColors.accent,
                      ),
                    ),
                  ],
                ],
              ),
              if (remaining != null && total != null && total > 0) ...[
                const SizedBox(height: 5),
                TurnCountdownBar(
                  remainingSeconds: remaining,
                  totalSeconds: total,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildOpponentCard(
    RoomState room,
    RoomPlayer p, {
    bool compact = false,
  }) {
    final isTurn = _activePlayerId(room) == p.playerId && !_freePlay(room);
    final vote = room.activeVote;
    final revealedCards = p.hand;
    final avatarSize = compact ? 26.0 : 32.0;
    final ringSize = compact ? 34.0 : 40.0;
    final backCount = math.min(p.handCount, compact ? 3 : 5);
    final backWidth = compact ? 18.0 : 24.0;
    final backStep = compact ? 6.0 : 9.0;

    final avatarWidget = PlayerAvatarWidget(
      baseUrl: app.serverUrl,
      avatarUrl: p.avatarUrl,
      nickname: p.nickname,
      size: avatarSize,
      highlight: isTurn,
      onTap: () => showPlayerCardSheet(
        context,
        appState: app,
        profileId: p.profileId,
        fallbackNickname: p.nickname,
        fallbackAvatarUrl: p.avatarUrl,
        fallbackTitle: p.title,
      ),
    );

    return Opacity(
      opacity: p.eliminated ? 0.55 : 1.0,
      child: Container(
        padding: EdgeInsets.all(compact ? 6 : 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isTurn ? XCardColors.sky : XCardColors.line,
            width: isTurn ? 1.8 : 1,
          ),
          boxShadow: isTurn
              ? const [
                  BoxShadow(
                    color: Color(0x284F6EF7),
                    blurRadius: 10,
                    spreadRadius: 1,
                  ),
                ]
              : const [
                  BoxShadow(
                    color: Color(0x1226325B),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (isTurn)
                  LiveTurnTimerBuilder(
                    appState: app,
                    builder: (_, rem, total) => CountdownRingWidget(
                      remainingSeconds: rem,
                      totalSeconds: total,
                      size: ringSize,
                      strokeWidth: 2.6,
                      child: avatarWidget,
                    ),
                  )
                else
                  avatarWidget,
                SizedBox(width: compact ? 4 : 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 11 : 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p.connected
                                  ? XCardColors.mint
                                  : XCardColors.muted,
                            ),
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              _roleLabels[p.role] ?? p.role,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 10 : 10.5,
                                fontWeight: p.role == 'landlord'
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: p.role == 'landlord'
                                    ? XCardColors.amber
                                    : XCardColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Mini card backs or revealed hand (scale-down safe for 4-player phones)
            if (revealedCards != null && revealedCards.isNotEmpty)
              SizedBox(
                height: 54,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: revealedCards.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 3),
                  itemBuilder: (_, idx) => PlayingCardWidget(
                    card: revealedCards[idx],
                    baseUrl: app.serverUrl,
                    facesMap: _facesForPlayer(p),
                    width: 36,
                  ),
                ),
              )
            else
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (backCount > 0) ...[
                      SizedBox(
                        height: backWidth * 7 / 5 + 2,
                        width: (backCount - 1) * backStep + backWidth,
                        child: Stack(
                          children: [
                            for (int i = 0; i < backCount; i++)
                              Positioned(
                                left: i * backStep,
                                child: CardBackWidget(
                                  baseUrl: app.serverUrl,
                                  width: backWidth,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    XCardBadge(
                      '${p.handCount}张',
                      tone: p.handCount <= 3
                          ? XBadgeTone.danger
                          : XBadgeTone.gold,
                      compact: true,
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              alignment: WrapAlignment.center,
              children: [
                if (p.passed)
                  const XCardBadge('不出', compact: true),
                if (p.eliminated)
                  const XCardBadge(
                    '已淘汰',
                    tone: XBadgeTone.danger,
                    compact: true,
                  ),
                if (p.won)
                  const XCardBadge(
                    '获胜',
                    tone: XBadgeTone.gold,
                    compact: true,
                  ),
                if (vote != null && vote.status == 'open')
                  vote.targetPlayerId == p.playerId
                      ? const XCardBadge(
                          '表决目标',
                          tone: XBadgeTone.gold,
                          compact: true,
                        )
                      : XCardBadge(
                          vote.votes[p.playerId] == 'agree' ? '✓ 同意' : '待表态',
                          tone: vote.votes[p.playerId] == 'agree'
                              ? XBadgeTone.success
                              : XBadgeTone.neutral,
                          compact: true,
                        ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCenterPiles(RoomState room, RoomPlayer? me) {
    final allowDraw = room.rule.dealing.allowManualDraw;
    final hasDeck = allowDraw || room.drawPileCount > 0;
    final canTapDraw = _canDraw(room, me) && app.connection == 'connected';
    final hasBottom =
        room.bottomCards.isNotEmpty || room.bottomCardsCount > 0;

    if (!hasDeck && !hasBottom) return const SizedBox.shrink();

    return Wrap(
      spacing: 14,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (hasDeck)
          InkWell(
            onTap: canTapDraw
                ? () => _sendAction('draw_card', {'count': 1})
                : null,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: canTapDraw ? 0.92 : 0.65),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: canTapDraw ? XCardColors.sky : XCardColors.line,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CardBackWidget(baseUrl: app.serverUrl, width: 28),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        allowDraw ? '摸牌堆' : '牌堆',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: canTapDraw
                              ? XCardColors.accent
                              : XCardColors.secondary,
                        ),
                      ),
                      Text(
                        '余 ${room.drawPileCount} 张',
                        style: const TextStyle(
                          fontSize: 11,
                          color: XCardColors.muted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (hasBottom)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: XCardColors.line),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '底牌',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: XCardColors.secondary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (room.bottomCards.isNotEmpty)
                    ...room.bottomCards.map(
                      (c) => Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: PlayingCardWidget(
                          card: c,
                          baseUrl: app.serverUrl,
                          width: 30,
                        ),
                      ),
                    )
                  else
                    ...List.generate(
                      room.bottomCardsCount,
                      (_) => Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: CardBackWidget(
                          baseUrl: app.serverUrl,
                          width: 28,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBiddingPanel(
    RoomState room,
    BiddingState bidding,
    RoomPlayer? me,
  ) {
    final myTurn =
        bidding.currentBidderId == me?.playerId &&
        app.connection == 'connected';
    return XCardPanel(
      padding: const EdgeInsets.all(14),
      borderColor: myTurn ? XCardColors.sky : XCardColors.line,
      child: Column(
        children: [
          const XCardEyebrow('LANDLORD BIDDING · 叫地主'),
          const SizedBox(height: 4),
          Text(
            myTurn
                ? '轮到你叫分（当前最高 ${bidding.highestScore} 分）'
                : '${_playerName(room, bidding.currentBidderId)} 正在叫分…',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: room.players.map((p) {
              final score = bidding.bids[p.playerId];
              final label = score == null
                  ? '待叫'
                  : score == 0
                  ? '不叫'
                  : '$score分';
              return XCardBadge('${p.nickname}：$label', compact: true);
            }).toList(),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [0, 1, 2, 3].map((score) {
              final allowed = myTurn &&
                  score <= room.rule.bidding.maxScore &&
                  (score == 0 || score > bidding.highestScore);
              if (score == 0) {
                return OutlinedButton(
                  onPressed: allowed
                      ? () => _sendAction('bid', {'score': 0})
                      : null,
                  child: const Text('不叫'),
                );
              }
              return XPrimaryButton(
                label: '$score 分',
                compact: true,
                onPressed: allowed
                    ? () => _sendAction('bid', {'score': score})
                    : null,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildTablePlaysArea(RoomState room, RoomPlayer? me) {
    final latestByPlayer = <String, PlayRecord>{};
    for (final play in room.tablePlays) {
      latestByPlayer[play.playerId] = play;
    }
    final latestPlay = room.tablePlays.last;
    final ordered = latestByPlayer.values.toList();

    return Column(
      children: ordered.map((play) {
        final player = room.players
            .where((p) => p.playerId == play.playerId)
            .firstOrNull;
        final isCurrent = identical(play, latestPlay) ||
            (play.playerId == latestPlay.playerId &&
                play.evaluated.cardIds.join(',') ==
                    latestPlay.evaluated.cardIds.join(','));
        final patternName =
            kPatternLabels[play.evaluated.patternType] ??
            play.evaluated.patternType;
        final isMe = play.playerId == me?.playerId;

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          decoration: BoxDecoration(
            color: isCurrent
                ? Colors.white.withValues(alpha: 0.92)
                : Colors.white.withValues(alpha: 0.68),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isCurrent ? XCardColors.sky : XCardColors.line,
              width: isCurrent ? 1.4 : 1,
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isCurrent)
                    const Icon(
                      Icons.diamond_rounded,
                      size: 11,
                      color: XCardColors.accent,
                    ),
                  if (isCurrent) const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      isMe ? '你' : (player?.nickname ?? '玩家'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: isCurrent ? XCardColors.accent : XCardColors.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  XCardBadge(
                    '$patternName · ${play.cards.length}张',
                    tone: ['bomb', 'rocket'].contains(play.evaluated.patternType)
                        ? XBadgeTone.danger
                        : isCurrent
                        ? XBadgeTone.accent
                        : XBadgeTone.neutral,
                    compact: true,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _OverlappingCardRow(
                cards: play.cards,
                baseUrl: app.serverUrl,
                facesMap: _facesForPlayer(player),
                cardWidth: 50,
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildActiveVoteBanner(
    RoomState room,
    VoteState vote,
    RoomPlayer? me,
    bool isHost,
  ) {
    final agreed = vote.votes.values.where((v) => v == 'agree').length;
    final total = math.max(1, vote.eligibleVoters.length);
    final isEligible =
        me != null && vote.eligibleVoters.contains(me.playerId);
    final hasVoted = me != null && vote.votes.containsKey(me.playerId);
    final canVote =
        isEligible && !hasVoted && app.connection == 'connected';
    final canCancel =
        (isHost || vote.proposerId == me?.playerId) &&
        app.connection == 'connected';
    final verdictLabel = vote.verdict == 'win' ? '判定获胜' : '判定淘汰';

    return XCardPanel(
      color: XCardColors.cream,
      borderColor: XCardColors.goldBorder,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const XCardBadge(
                '表决进行中',
                tone: XBadgeTone.gold,
                icon: Icons.how_to_vote_rounded,
                compact: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_playerName(room, vote.targetPlayerId)} · $verdictLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: XCardColors.text,
                  ),
                ),
              ),
              XCardBadge(
                '同意 $agreed/$total',
                tone: XBadgeTone.success,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '由 ${_playerName(room, vote.proposerId)} 发起${vote.reason.isNotEmpty ? " · ${vote.reason}" : ""}',
            style: const TextStyle(fontSize: 11.5, color: XCardColors.secondary),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: agreed / total,
              minHeight: 5,
              backgroundColor: Colors.white,
              valueColor: const AlwaysStoppedAnimation(XCardColors.mint),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: vote.eligibleVoters.map((id) {
              final decision = vote.votes[id];
              return XCardBadge(
                '${_playerName(room, id)} · ${decision == "agree" ? "同意" : decision == "disagree" ? "反对" : "待表态"}',
                tone: decision == 'agree'
                    ? XBadgeTone.success
                    : decision == 'disagree'
                    ? XBadgeTone.danger
                    : XBadgeTone.neutral,
                compact: true,
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (canVote) ...[
                XPrimaryButton(
                  label: '同意',
                  icon: Icons.thumb_up_alt_outlined,
                  compact: true,
                  onPressed: () => _sendAction('cast_vote', {
                    'vote_id': vote.id,
                    'decision': 'agree',
                  }),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: XCardColors.danger,
                    side: const BorderSide(color: XCardColors.dangerBorder),
                    backgroundColor: XCardColors.blush,
                    minimumSize: const Size(0, 36),
                  ),
                  onPressed: () => _sendAction('cast_vote', {
                    'vote_id': vote.id,
                    'decision': 'disagree',
                  }),
                  icon: const Icon(Icons.thumb_down_alt_outlined, size: 15),
                  label: const Text('反对'),
                ),
              ] else if (me?.playerId == vote.targetPlayerId)
                const Text(
                  '你是本次表决目标，等待其他玩家一致表态。',
                  style: TextStyle(fontSize: 11.5, color: XCardColors.amber),
                ),
              if (canCancel)
                TextButton(
                  onPressed: () =>
                      _sendAction('cancel_vote', {'vote_id': vote.id}),
                  child: const Text('取消表决'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFinishedBanner(RoomState room, bool isHost) {
    final winnerNames = room.winners
        .map((id) => _playerName(room, id))
        .join('、');
    return XCardPanel(
      color: XCardColors.foam,
      borderColor: XCardColors.mintBorder,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const XCardBadge(
                '本局结算',
                tone: XBadgeTone.success,
                icon: Icons.emoji_events_rounded,
                compact: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '✦ ${winnerNames.isEmpty ? "本局结束" : "$winnerNames 获胜"}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: XCardColors.valid,
                  ),
                ),
              ),
            ],
          ),
          if (room.winSummary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              room.winSummary,
              style: const TextStyle(fontSize: 12, color: XCardColors.secondary),
            ),
          ],
          if (room.rule.bidding.enabled) ...[
            const SizedBox(height: 4),
            Text(
              '底分 ${room.baseScore} × 倍率 ${room.multiplier} = ${room.baseScore * room.multiplier}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: XCardColors.amber,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (isHost) ...[
                XPrimaryButton(
                  label: '再来一局',
                  icon: Icons.replay_rounded,
                  compact: true,
                  onPressed: () =>
                      _sendAction('restart_game', {'mode': 'rematch'}),
                ),
                OutlinedButton(
                  onPressed: () =>
                      _sendAction('restart_game', {'mode': 'lobby'}),
                  child: const Text('返回大厅'),
                ),
              ] else
                const Text(
                  '等待房主开启下一局…',
                  style: TextStyle(fontSize: 12, color: XCardColors.muted),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 4. BOTTOM HAND DOCK (Touch Horizontal Drag-to-Select + Action Bar)
  // ===========================================================================

  Widget _buildHandDock(
    RoomState room,
    RoomPlayer? me,
    bool manual,
    bool isHost,
  ) {
    if (me == null) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: Text('未找到当前座位，请尝试重连。'),
      );
    }

    final hand = me.hand ?? const <PlayingCard>[];
    final ordered = _ascendingHand ? hand.reversed.toList() : hand;
    final playing = room.phase == 'playing';
    final isMyTurn = room.currentTurnPlayerId == me.playerId;
    final canAct = playing &&
        !me.eliminated &&
        app.connection == 'connected' &&
        (_freePlay(room) || isMyTurn);

    final selectedCards = hand
        .where((c) => app.selectedCardIds.contains(c.id))
        .toList();
    final evaluated = selectedCards.isEmpty
        ? null
        : evaluatePlay(selectedCards, room.rule);
    final prev = room.currentTrickPlay?.evaluated;
    final beats = evaluated != null &&
        (manual || prev == null || canBeat(evaluated, prev, room.rule));
    final playAllowed = canAct &&
        selectedCards.isNotEmpty &&
        (manual || (evaluated != null && beats));

    final canPass = canAct &&
        (manual ||
            room.currentTrickPlay != null ||
            room.rule.judging.allowPassWhenLeading);
    final allowDraw = room.rule.dealing.allowManualDraw;
    final canVoteNow = playing &&
        room.activeVote == null &&
        room.rule.judging.manualVoteVerdicts.isNotEmpty &&
        app.connection == 'connected';

    // Selection Pattern Status Pill
    Widget? patternPill;
    if (app.smartNotice.isNotEmpty) {
      patternPill = XCardBadge(
        app.smartNotice,
        tone: XBadgeTone.accent,
        compact: true,
      );
    } else if (selectedCards.isNotEmpty) {
      if (manual) {
        patternPill = XCardBadge(
          '✦ 自由出牌 · ${selectedCards.length}张',
          tone: XBadgeTone.accent,
          compact: true,
        );
      } else if (evaluated == null) {
        patternPill = const XCardBadge(
          '✗ 牌型不合法',
          tone: XBadgeTone.danger,
          compact: true,
        );
      } else if (!beats) {
        patternPill = XCardBadge(
          '△ ${kPatternLabels[evaluated.patternType] ?? evaluated.patternType} · 无法压过',
          tone: XBadgeTone.gold,
          compact: true,
        );
      } else {
        patternPill = XCardBadge(
          '✓ ${kPatternLabels[evaluated.patternType] ?? evaluated.patternType} · ${evaluated.length}张',
          tone: ['bomb', 'rocket'].contains(evaluated.patternType)
              ? XBadgeTone.danger
              : XBadgeTone.success,
          compact: true,
        );
      }
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(
          top: BorderSide(
            color: isMyTurn && playing ? XCardColors.sky : XCardColors.line,
            width: isMyTurn && playing ? 1.8 : 1,
          ),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A22305C),
            blurRadius: 18,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          // Top info strip: Role + Count + Selected Pattern + Sort/Swipe toggles
          Row(
            children: [
              XCardBadge(
                _roleLabels[me.role] ?? me.role,
                tone: me.role == 'landlord'
                    ? XBadgeTone.gold
                    : XBadgeTone.neutral,
                compact: true,
              ),
              const SizedBox(width: 5),
              Text(
                '${hand.length}张',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: XCardColors.secondary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: patternPill ??
                      Text(
                        _dragSelectMode
                            ? '左右滑动可智能选牌'
                            : '当前为滚动手牌模式',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: XCardColors.muted,
                        ),
                      ),
                ),
              ),
              _MiniTogglePill(
                label: _ascendingHand ? '点数 ↑' : '点数 ↓',
                active: _ascendingHand,
                onTap: () => setState(() => _ascendingHand = !_ascendingHand),
              ),
              const SizedBox(width: 5),
              _MiniTogglePill(
                label: _dragSelectMode ? '滑选' : '滚动',
                icon: _dragSelectMode
                    ? Icons.swipe_rounded
                    : Icons.pan_tool_alt_outlined,
                active: _dragSelectMode,
                onTap: () => setState(() {
                  _dragSelectMode = !_dragSelectMode;
                  _dragPreviewIds = const {};
                }),
              ),
            ],
          ),

          const SizedBox(height: 6),

          // Interactive Hand Cards Strip (with Horizontal Drag-to-Select + Haptics!)
          SizedBox(
            height: 126,
            child: ordered.isEmpty
                ? Center(
                    child: Text(
                      playing && allowDraw && !me.eliminated
                          ? '手中暂无牌，点击上方牌堆或下方「摸牌」'
                          : '手中没有牌',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: XCardColors.muted,
                      ),
                    ),
                  )
                : _InteractiveHandFan(
                    cards: ordered,
                    baseUrl: app.serverUrl,
                    facesMap: _facesForPlayer(me),
                    selectedIds: app.selectedCardIds,
                    dragPreviewIds: _dragPreviewIds,
                    interactive: playing && !me.eliminated,
                    dragSelectMode: _dragSelectMode,
                    scrollController: _handScrollController,
                    onTapCard: (card) {
                      HapticFeedback.selectionClick();
                      app.toggleCard(card.id);
                    },
                    onDragPreviewChanged: (ids) {
                      setState(() => _dragPreviewIds = ids);
                    },
                    onSweepCommitted: (swept) {
                      setState(() => _dragPreviewIds = const {});
                      app.applySweepSelection(swept);
                    },
                  ),
          ),

          const SizedBox(height: 6),

          // Primary Action Bar
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                XPrimaryButton(
                  label: '出牌',
                  icon: Icons.send_rounded,
                  compact: true,
                  onPressed: playAllowed ? () => _sendAction('play_cards') : null,
                ),
                const SizedBox(width: 6),
                if (manual) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: XCardColors.gold,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                    ),
                    onPressed: canVoteNow
                        ? () => _openVoteNominationSheet(room, me)
                        : null,
                    icon: const Icon(Icons.how_to_vote_rounded, size: 15),
                    label: const Text('✦ 表决'),
                  ),
                  const SizedBox(width: 6),
                ],
                if (allowDraw) ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: _canDraw(room, me) &&
                            app.connection == 'connected'
                        ? () => _sendAction('draw_card', {'count': 1})
                        : null,
                    icon: const Icon(Icons.style_outlined, size: 15),
                    label: const Text('摸牌'),
                  ),
                  const SizedBox(width: 6),
                ],
                if (!manual) ...[
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: canAct ? () => _sendAction('request_hint') : null,
                    child: const Text('提示'),
                  ),
                  const SizedBox(width: 6),
                ],
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: canPass ? () => _sendAction('pass_turn') : null,
                  child: const Text('过牌'),
                ),
                const SizedBox(width: 6),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: app.selectedCardIds.isNotEmpty
                      ? app.clearSelection
                      : null,
                  child: const Text('重选'),
                ),
                if (isHost && room.rule.dealing.mode == 'manual_draw') ...[
                  const SizedBox(width: 6),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                    ),
                    onPressed: playing && app.connection == 'connected'
                        ? () => _sendAction('deal_round')
                        : null,
                    child: const Text('全员发1张'),
                  ),
                ],
                if (manual) ...[
                  const SizedBox(width: 6),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                    ),
                    onPressed: playing &&
                            !me.eliminated &&
                            app.connection == 'connected'
                        ? () => _sendAction('clear_table')
                        : null,
                    child: const Text('清桌'),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                    ),
                    onPressed: playing && app.connection == 'connected'
                        ? () => _sendAction('toggle_reveal_hand', {
                            'revealed': !me.handRevealed,
                          })
                        : null,
                    child: Text(me.handRevealed ? '藏牌' : '亮牌'),
                  ),
                ],
              ],
            ),
          ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // 5. MODALS: Vote Nomination, Table Settings, Chat & Action Log
  // ===========================================================================

  Future<void> _openVoteNominationSheet(RoomState room, RoomPlayer me) {
    if (room.rule.judging.manualVoteVerdicts.isEmpty) return Future.value();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VoteNominationSheet(
        room: room,
        me: me,
        onSubmit: (targetId, verdict, reason) {
          _sendAction('propose_vote', {
            'target_player_id': targetId,
            'verdict': verdict,
            'reason': reason,
          });
        },
      ),
    );
  }

  Future<void> _openTableSettingsSheet(RoomState room, bool isHost) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: XCardColors.line),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '牌桌设置',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    XCardBadge(
                      _phaseLabels[room.phase] ?? room.phase,
                      compact: true,
                    ),
                    XCardBadge(
                      timerLabel(room.rule),
                      tone: XBadgeTone.gold,
                      compact: true,
                    ),
                    XCardBadge('牌堆 ${room.drawPileCount}', compact: true),
                    XCardBadge('弃牌 ${room.discardPileCount}', compact: true),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('显示他人自定义卡面'),
                  subtitle: const Text('关闭后对手打出的牌将统一显示基础卡面'),
                  value: _showOtherFaces,
                  onChanged: (v) {
                    setSheetState(() => _showOtherFaces = v);
                    setState(() => _showOtherFaces = v);
                  },
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _copyText(_inviteUrl(room.roomCode), '邀请链接');
                      },
                      icon: const Icon(Icons.link_rounded, size: 16),
                      label: const Text('复制邀请链接'),
                    ),
                    if (isHost)
                      OutlinedButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _sendAction('restart_game', {'mode': 'lobby'});
                        },
                        child: const Text('重置回大厅'),
                      ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _confirmLeaveRoom();
                      },
                      icon: const Icon(
                        Icons.logout_rounded,
                        size: 16,
                        color: XCardColors.danger,
                      ),
                      label: const Text(
                        '离开房间',
                        style: TextStyle(color: XCardColors.danger),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openChatAndLogSheet(RoomState room) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ChatAndLogSheet(
        appState: app,
        initialRoom: room,
        formatLog: _formatLog,
        onSendChat: (text) => _sendAction('chat', {'text': text}),
      ),
    );
  }

  String _formatLog(RoomState room, Map<String, dynamic> entry) {
    final action = entry['action']?.toString() ?? '';
    final name = _playerName(
      room,
      (entry['player_id'] ?? entry['voter_id'])?.toString(),
    );
    final vote = entry['vote'] is Map ? entry['vote'] as Map : null;
    return switch (action) {
      'deal' => '洗牌发牌',
      'bid' =>
        '$name · ${(entry['score'] ?? 0) == 0 ? "不叫" : "${entry['score']} 分"}',
      'landlord' => '$name 成为地主（底分 ${entry['score']}）',
      'play' =>
        '$name 打出 ${kPatternLabels[entry['pattern']] ?? entry['pattern']} · ${(entry['card_ids'] as List?)?.length ?? 0} 张',
      'pass' => '$name 过牌',
      'draw' => '$name 摸了 ${entry['count'] ?? 1} 张牌',
      'deal_round' => '房主向全员各发 1 张牌',
      'clear_table' => '$name 清空桌面',
      'reveal_hand' => '$name ${entry['revealed'] == true ? "公开手牌" : "隐藏手牌"}',
      'cast_vote' =>
        '$name 投票${entry['decision'] == "agree" ? "同意" : "反对"}',
      'propose_vote' =>
        vote != null
            ? '${_playerName(room, vote['proposer_id']?.toString())} 发起对 ${_playerName(room, vote['target_player_id']?.toString())} 的${vote['verdict'] == "win" ? "获胜" : "淘汰"}表决'
            : '发起全员表决',
      'vote_resolved' =>
        vote != null
            ? '表决${const {"passed": "已通过", "rejected": "被否决", "cancelled": "已取消"}[vote['status']] ?? vote['status']}'
            : '表决结束',
      'timeout_notice' => '$name 回合超时提醒',
      'finish' => '本局结束 · ${entry['summary'] ?? ""}',
      _ => action,
    };
  }
}

class _VoteNominationSheet extends StatefulWidget {
  final RoomState room;
  final RoomPlayer me;
  final void Function(String targetId, String verdict, String reason) onSubmit;

  const _VoteNominationSheet({
    required this.room,
    required this.me,
    required this.onSubmit,
  });

  @override
  State<_VoteNominationSheet> createState() => _VoteNominationSheetState();
}

class _VoteNominationSheetState extends State<_VoteNominationSheet> {
  final _reasonController = TextEditingController();
  late String _verdict;
  late String _targetId;

  @override
  void initState() {
    super.initState();
    _verdict = widget.room.rule.judging.manualVoteVerdicts.first;
    _targetId = widget.me.playerId;
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final verdicts = widget.room.rule.judging.manualVoteVerdicts;
    final eligibleTargets = widget.room.players.where((p) {
      if (_verdict == 'eliminate' && p.eliminated) return false;
      return true;
    }).toList();
    if (!eligibleTargets.any((p) => p.playerId == _targetId) &&
        eligibleTargets.isNotEmpty) {
      _targetId = eligibleTargets.first.playerId;
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: XCardColors.line),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          XCardEyebrow('MANUAL VOTE · 人工表决'),
                          SizedBox(height: 4),
                          Text(
                            '发起全员表决',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('vote-target-$_verdict-$_targetId'),
                  initialValue: eligibleTargets.any(
                    (p) => p.playerId == _targetId,
                  )
                      ? _targetId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '选择目标玩家'),
                  items: eligibleTargets
                      .map(
                        (p) => DropdownMenuItem(
                          value: p.playerId,
                          child: Text(
                            '${p.nickname}${p.playerId == widget.me.playerId ? " (你)" : ""}${p.eliminated ? " (已淘汰)" : ""}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _targetId = v);
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: verdicts.map((v) {
                    final selected = _verdict == v;
                    return ChoiceChip(
                      label: Text(v == 'win' ? '判定获胜' : '判定淘汰'),
                      selected: selected,
                      onSelected: (_) => setState(() => _verdict = v),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _reasonController,
                  maxLength: 300,
                  decoration: const InputDecoration(
                    labelText: '表决理由（可选）',
                    hintText: '例如：已完成约定获胜条件',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: XCardColors.ice,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    '除被表决者外，所有在座玩家必须一致同意才能通过；任意一人反对即否决。发起人若不是目标将自动计为同意。',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: XCardColors.secondary,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                XPrimaryButton(
                  label: '发起表决',
                  icon: Icons.how_to_vote_rounded,
                  expand: true,
                  onPressed: eligibleTargets.isEmpty
                      ? null
                      : () {
                          widget.onSubmit(
                            _targetId,
                            _verdict,
                            _reasonController.text.trim(),
                          );
                          Navigator.of(context).pop();
                        },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatAndLogSheet extends StatefulWidget {
  final XCardAppState appState;
  final RoomState initialRoom;
  final String Function(RoomState, Map<String, dynamic>) formatLog;
  final ValueChanged<String> onSendChat;

  const _ChatAndLogSheet({
    required this.appState,
    required this.initialRoom,
    required this.formatLog,
    required this.onSendChat,
  });

  @override
  State<_ChatAndLogSheet> createState() => _ChatAndLogSheetState();
}

class _ChatAndLogSheetState extends State<_ChatAndLogSheet> {
  final _chatInput = TextEditingController();
  int _tab = 0;

  @override
  void dispose() {
    _chatInput.dispose();
    super.dispose();
  }

  void _send() {
    if (widget.appState.connection != 'connected') return;
    final text = _chatInput.text.trim();
    if (text.isEmpty) return;
    widget.onSendChat(text);
    _chatInput.clear();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final availableHeight =
        media.size.height - media.viewInsets.bottom - media.padding.top - 52;
    final sheetHeight = math.min(
      media.size.height * 0.62,
      math.max(220.0, availableHeight),
    );

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (ctx, _) {
        final currentRoom = widget.appState.roomState ?? widget.initialRoom;
        final messages = widget.appState.chatMessages;
        final logs = currentRoom.actionLog.reversed.take(80).toList();

        return Padding(
          padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
          child: SafeArea(
            child: Container(
              height: sheetHeight,
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: XCardColors.line),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              ChoiceChip(
                                label: Text('聊天 (${messages.length})'),
                                selected: _tab == 0,
                                onSelected: (_) => setState(() => _tab = 0),
                              ),
                              const SizedBox(width: 8),
                              ChoiceChip(
                                label: Text('行动记录 (${logs.length})'),
                                selected: _tab == 1,
                                onSelected: (_) => setState(() => _tab = 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const Divider(),
                  Expanded(
                    child: _tab == 0
                        ? messages.isEmpty
                              ? const Center(
                                  child: Text(
                                    '还没有聊天记录',
                                    style: TextStyle(color: XCardColors.muted),
                                  ),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  itemCount: messages.length,
                                  itemBuilder: (_, idx) {
                                    final m = messages[idx];
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Text.rich(
                                        TextSpan(
                                          children: [
                                            TextSpan(
                                              text: '${m.nickname}：',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: XCardColors.accent,
                                                fontSize: 13,
                                              ),
                                            ),
                                            TextSpan(
                                              text: m.text,
                                              style: const TextStyle(
                                                fontSize: 13,
                                                color: XCardColors.text,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                )
                        : logs.isEmpty
                        ? const Center(
                            child: Text(
                              '对局开始后行动会记录在这里',
                              style: TextStyle(color: XCardColors.muted),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: logs.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 12),
                            itemBuilder: (_, idx) => Text(
                              widget.formatLog(currentRoom, logs[idx]),
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                  ),
                  if (_tab == 0) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _chatInput,
                            maxLength: 300,
                            decoration: const InputDecoration(
                              hintText: '发送消息…',
                              counterText: '',
                            ),
                            onSubmitted: (_) => _send(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: widget.appState.connection == 'connected'
                              ? _send
                              : null,
                          child: const Text('发送'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// =============================================================================
// Interactive Hand Fan with Native Touch Horizontal Drag-to-Select & Haptics
// =============================================================================

class _InteractiveHandFan extends StatefulWidget {
  final List<PlayingCard> cards;
  final String baseUrl;
  final Map<String, String> facesMap;
  final Set<String> selectedIds;
  final Set<String> dragPreviewIds;
  final bool interactive;
  final bool dragSelectMode;
  final ScrollController scrollController;
  final ValueChanged<PlayingCard> onTapCard;
  final ValueChanged<Set<String>> onDragPreviewChanged;
  final ValueChanged<List<PlayingCard>> onSweepCommitted;

  const _InteractiveHandFan({
    required this.cards,
    required this.baseUrl,
    required this.facesMap,
    required this.selectedIds,
    required this.dragPreviewIds,
    required this.interactive,
    required this.dragSelectMode,
    required this.scrollController,
    required this.onTapCard,
    required this.onDragPreviewChanged,
    required this.onSweepCommitted,
  });

  @override
  State<_InteractiveHandFan> createState() => _InteractiveHandFanState();
}

class _InteractiveHandFanState extends State<_InteractiveHandFan> {
  int? _dragStartIdx;
  int? _dragLastIdx;

  @override
  void didUpdateWidget(_InteractiveHandFan oldWidget) {
    super.didUpdateWidget(oldWidget);
    final cardsChanged = oldWidget.cards.length != widget.cards.length ||
        [
          for (int i = 0; i < widget.cards.length; i++)
            oldWidget.cards[i].id != widget.cards[i].id,
        ].any((changed) => changed);
    if (cardsChanged || !widget.interactive || !widget.dragSelectMode) {
      _dragStartIdx = null;
      _dragLastIdx = null;
    }
  }

  int _indexAt(double localX, double cardWidth, double step, int count) {
    if (count <= 1) return 0;
    final maxIdx = count - 1;
    // Last card owns its full width; preceding cards own `step` width.
    if (localX >= maxIdx * step) return maxIdx;
    if (localX <= 0) return 0;
    return (localX / step).floor().clamp(0, maxIdx);
  }

  void _updateSweep(int idx) {
    if (_dragStartIdx == null || idx == _dragLastIdx || widget.cards.isEmpty) {
      return;
    }
    final maxIdx = widget.cards.length - 1;
    final start = _dragStartIdx!.clamp(0, maxIdx);
    final curr = idx.clamp(0, maxIdx);
    _dragStartIdx = start;
    _dragLastIdx = curr;
    HapticFeedback.selectionClick();
    final lo = math.min(start, curr);
    final hi = math.max(start, curr);
    final ids = <String>{
      for (int i = lo; i <= hi; i++) widget.cards[i].id,
    };
    widget.onDragPreviewChanged(ids);
  }

  void _endSweep() {
    final start = _dragStartIdx;
    final last = _dragLastIdx;
    _dragStartIdx = null;
    _dragLastIdx = null;
    if (start == null || last == null || widget.cards.isEmpty) {
      widget.onDragPreviewChanged(const {});
      return;
    }
    final maxIdx = widget.cards.length - 1;
    final lo = math.min(start, last).clamp(0, maxIdx);
    final hi = math.max(start, last).clamp(0, maxIdx);
    if (lo == hi) {
      widget.onDragPreviewChanged(const {});
      widget.onTapCard(widget.cards[lo]);
      return;
    }
    widget.onSweepCommitted(widget.cards.sublist(lo, hi + 1));
  }

  double _scrollOffset() =>
      widget.scrollController.hasClients ? widget.scrollController.offset : 0.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = widget.cards.length;
        final availW = math.max(200.0, constraints.maxWidth);
        // Adapt card width & step so 17-20 Landlord cards fit cleanly inside 340dp phones!
        final cardW = (count >= 17 && availW < 380) ? 60.0 : 70.0;
        const maxStep = 44.0;
        final fitStep = count <= 1 ? cardW : (availW - cardW) / (count - 1);
        final minStep = math.max(12.5, math.min(17.5, fitStep));
        final idealStep = count <= 1
            ? cardW
            : fitStep.clamp(minStep, maxStep);
        final totalW = count <= 1 ? cardW : (count - 1) * idealStep + cardW;
        final startOffset = math.max(0.0, (availW - totalW) / 2);

        final stack = SizedBox(
          width: math.max(availW, totalW),
          height: 122,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (int i = 0; i < count; i++)
                Positioned(
                  left: startOffset + i * idealStep,
                  bottom: 4,
                  child: PlayingCardWidget(
                    card: widget.cards[i],
                    baseUrl: widget.baseUrl,
                    facesMap: widget.facesMap,
                    width: cardW,
                    selected: widget.selectedIds.contains(widget.cards[i].id),
                    dragPreview: widget.dragPreviewIds.contains(
                      widget.cards[i].id,
                    ),
                    interactive: widget.interactive && !widget.dragSelectMode,
                    onTap: widget.interactive && !widget.dragSelectMode
                        ? () => widget.onTapCard(widget.cards[i])
                        : null,
                  ),
                ),
            ],
          ),
        );

        if (widget.interactive && widget.dragSelectMode) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              if (count == 0) return;
              final x = details.localPosition.dx + _scrollOffset() - startOffset;
              if (x < -8 || x > totalW + 8) return;
              final idx = _indexAt(x, cardW, idealStep, count);
              widget.onTapCard(widget.cards[idx]);
            },
            onHorizontalDragStart: (details) {
              if (count == 0) return;
              final x = details.localPosition.dx + _scrollOffset() - startOffset;
              final idx = _indexAt(x, cardW, idealStep, count);
              _dragStartIdx = idx;
              _dragLastIdx = idx;
              HapticFeedback.selectionClick();
              widget.onDragPreviewChanged({widget.cards[idx].id});
            },
            onHorizontalDragUpdate: (details) {
              if (count == 0) return;
              final x = details.localPosition.dx + _scrollOffset() - startOffset;
              final idx = _indexAt(x, cardW, idealStep, count);
              _updateSweep(idx);
            },
            onHorizontalDragEnd: (_) => _endSweep(),
            onHorizontalDragCancel: () {
              _dragStartIdx = null;
              _dragLastIdx = null;
              widget.onDragPreviewChanged(const {});
            },
            child: SingleChildScrollView(
              controller: widget.scrollController,
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: stack,
            ),
          );
        }

        return SingleChildScrollView(
          controller: widget.scrollController,
          scrollDirection: Axis.horizontal,
          child: stack,
        );
      },
    );
  }
}

class _OverlappingCardRow extends StatelessWidget {
  final List<PlayingCard> cards;
  final String baseUrl;
  final Map<String, String> facesMap;
  final double cardWidth;

  const _OverlappingCardRow({
    required this.cards,
    required this.baseUrl,
    required this.facesMap,
    this.cardWidth = 50,
  });

  @override
  Widget build(BuildContext context) {
    final step = cardWidth * 0.44;
    final totalW = cards.isEmpty
        ? cardWidth
        : (cards.length - 1) * step + cardWidth;
    final height = cardWidth * 7 / 5 + 4;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: totalW,
        height: height,
        child: Stack(
          children: [
            for (int i = 0; i < cards.length; i++)
              Positioned(
                left: i * step,
                top: 2,
                child: PlayingCardWidget(
                  card: cards[i],
                  baseUrl: baseUrl,
                  facesMap: facesMap,
                  width: cardWidth,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniTogglePill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  const _MiniTogglePill({
    required this.label,
    this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: active ? XCardColors.ice : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active ? XCardColors.sky : XCardColors.lineStrong,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 12,
                color: active ? XCardColors.accent : XCardColors.secondary,
              ),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: active ? XCardColors.accent : XCardColors.secondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
