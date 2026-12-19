import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/rule_model.dart';
import '../services/app_state.dart';
import '../theme/xcard_theme.dart';
import '../widgets/player_avatar.dart';

class CommunityScreen extends StatefulWidget {
  final XCardAppState appState;
  final ValueChanged<Map<String, dynamic>> onForkToEditor;
  final VoidCallback onCreatedRoom;

  const CommunityScreen({
    super.key,
    required this.appState,
    required this.onForkToEditor,
    required this.onCreatedRoom,
  });

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  final _searchCtrl = TextEditingController();

  String _dealingFilter = '';
  String _judgingFilter = '';
  int? _playersFilter;
  String _sort = 'popular';

  List<CommunityRuleEntry> _items = [];
  int _total = 0;
  bool _loading = false;
  bool _loadingMore = false;
  bool _busyAction = false;
  String? _error;
  String _loadedOrigin = '';
  bool _hadServerInfo = false;
  int _lastRulesCount = 0;
  int _requestSeq = 0;

  XCardAppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    app.addListener(_onAppStateChanged);
    _hadServerInfo = app.serverInfo != null;
    _lastRulesCount = app.rules.length;
    _bootLoad();
  }

  Future<void> _bootLoad() async {
    await app.initialize();
    if (!mounted) return;
    _loadedOrigin = app.serverUrl;
    await _load(reset: true);
  }

  @override
  void didUpdateWidget(CommunityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onAppStateChanged);
      widget.appState.addListener(_onAppStateChanged);
      _hadServerInfo = app.serverInfo != null;
      _lastRulesCount = app.rules.length;
      _bootLoad();
    }
  }

  void _onAppStateChanged() {
    if (!mounted) return;
    final hasInfo = app.serverInfo != null;
    final originChanged = _loadedOrigin.isNotEmpty && _loadedOrigin != app.serverUrl;
    final recovered = hasInfo && !_hadServerInfo && (_error != null || _items.isEmpty);
    final rulesChanged = hasInfo && app.rules.length != _lastRulesCount;
    _hadServerInfo = hasInfo;
    _lastRulesCount = app.rules.length;
    if (originChanged || recovered || rulesChanged) {
      _loadedOrigin = app.serverUrl;
      _load(reset: true);
    }
  }

  @override
  void dispose() {
    app.removeListener(_onAppStateChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _snack(String message, {bool isError = false}) {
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

  Future<void> _load({required bool reset}) async {
    final seq = ++_requestSeq;
    final origin = app.serverUrl;
    final offset = reset ? 0 : _items.length;
    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page = await app.api.listCommunityRules(
        q: _searchCtrl.text.trim(),
        dealingMode: _dealingFilter.isEmpty ? null : _dealingFilter,
        judgingMode: _judgingFilter.isEmpty ? null : _judgingFilter,
        players: _playersFilter,
        sort: _sort,
        limit: 12,
        offset: offset,
      );
      if (!mounted || seq != _requestSeq || origin != app.serverUrl) return;
      setState(() {
        _items = reset ? page.items : [..._items, ...page.items];
        _total = page.total;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } on Object catch (e) {
      if (!mounted || seq != _requestSeq || origin != app.serverUrl) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _like(CommunityRuleEntry entry) async {
    try {
      final res = await app.api.likeRule(entry.id);
      if (!mounted) return;
      final nextLikes = (res['likes'] as int?) ?? (entry.likes + 1);
      setState(() {
        _items = _items
            .map(
              (item) => item.id == entry.id
                  ? CommunityRuleEntry.fromJson({
                      ...item.toJson(),
                      'likes': nextLikes,
                    })
                  : item,
            )
            .toList();
      });
      _snack('已为「${entry.name}」点赞');
    } on Object catch (e) {
      _snack('点赞失败：$e', isError: true);
    }
  }

  Future<void> _fork(CommunityRuleEntry entry) async {
    try {
      await app.api.downloadRule(entry.id);
    } on Object {
      // Best-effort download counter increment.
    }
    if (!mounted) return;
    widget.onForkToEditor(entry.ruleDefinition.toJson());
  }

  Future<void> _createRoomWithRule(CommunityRuleEntry entry) async {
    if (app.roomState != null) {
      _snack('当前已在房间中，请先离开当前房间', isError: true);
      return;
    }
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      await app.createRoom({'rule_id': entry.id});
      if (!mounted) return;
      _snack('已使用「${entry.name}」创建房间！');
      widget.onCreatedRoom();
    } on Object catch (e) {
      _snack('创建房间失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  void _showRuleDetailSheet(CommunityRuleEntry entry) {
    const encoder = JsonEncoder.withIndent('  ');
    final pretty = encoder.convert(entry.ruleDefinition.toJson());
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          height: MediaQuery.sizeOf(ctx).height * 0.72,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: XCardColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const XCardEyebrow('RULE SPECIFICATION'),
                        const SizedBox(height: 3),
                        Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '复制 JSON',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: pretty));
                      _snack('已复制规则 JSON');
                    },
                    icon: const Icon(Icons.copy_rounded, size: 19),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: XCardColors.ice,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: XCardColors.line),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      pretty,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        height: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _fork(entry);
                      },
                      icon: const Icon(Icons.edit_note_rounded, size: 17),
                      label: const Text('二次编辑'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: XPrimaryButton(
                      label: '直接开房',
                      icon: Icons.play_arrow_rounded,
                      compact: true,
                      expand: true,
                      onPressed: app.roomState != null
                          ? null
                          : () {
                              Navigator.of(ctx).pop();
                              _createRoomWithRule(entry);
                            },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canLoadMore = !_loading && !_loadingMore && _items.length < _total;

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        children: [
          // Header & Search Filters
          XCardPanel(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const XCardEyebrow('RULE COMMUNITY · 玩法广场'),
                const SizedBox(height: 4),
                const Text(
                  '探索社区规则',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        decoration: const InputDecoration(
                          hintText: '搜索玩法名、作者或标签…',
                          prefixIcon: Icon(Icons.search_rounded, size: 19),
                        ),
                        onSubmitted: (_) => _load(reset: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _loading ? null : () => _load(reset: true),
                      child: const Text('搜索'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('comm-deal-$_dealingFilter'),
                        initialValue: _dealingFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '发牌方式'),
                        items: const [
                          DropdownMenuItem(value: '', child: Text('全部')),
                          DropdownMenuItem(
                            value: 'auto_deal',
                            child: Text('自动发牌'),
                          ),
                          DropdownMenuItem(
                            value: 'manual_draw',
                            child: Text('人工摸牌'),
                          ),
                        ],
                        onChanged: (v) {
                          setState(() => _dealingFilter = v ?? '');
                          _load(reset: true);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('comm-judge-$_judgingFilter'),
                        initialValue: _judgingFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '判定方式'),
                        items: const [
                          DropdownMenuItem(value: '', child: Text('全部')),
                          DropdownMenuItem(
                            value: 'auto_judge',
                            child: Text('自动判定'),
                          ),
                          DropdownMenuItem(
                            value: 'manual_judge',
                            child: Text('人工表决'),
                          ),
                        ],
                        onChanged: (v) {
                          setState(() => _judgingFilter = v ?? '');
                          _load(reset: true);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int?>(
                        key: ValueKey('comm-players-$_playersFilter'),
                        initialValue: _playersFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '人数'),
                        items: const [
                          DropdownMenuItem(value: null, child: Text('不限人数')),
                          DropdownMenuItem(value: 2, child: Text('支持 2 人')),
                          DropdownMenuItem(value: 3, child: Text('支持 3 人')),
                          DropdownMenuItem(value: 4, child: Text('支持 4 人')),
                        ],
                        onChanged: (v) {
                          setState(() => _playersFilter = v);
                          _load(reset: true);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('comm-sort-$_sort'),
                        initialValue: _sort,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '排序'),
                        items: const [
                          DropdownMenuItem(value: 'popular', child: Text('热门优先')),
                          DropdownMenuItem(value: 'newest', child: Text('最新发布')),
                          DropdownMenuItem(
                            value: 'downloads',
                            child: Text('最多使用'),
                          ),
                        ],
                        onChanged: (v) {
                          setState(() => _sort = v ?? 'popular');
                          _load(reset: true);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            XCardPanel(
              color: XCardColors.blush,
              borderColor: XCardColors.dangerBorder,
              child: Column(
                children: [
                  Text(
                    '加载社区规则失败：$_error',
                    style: const TextStyle(color: XCardColors.danger),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () => _load(reset: true),
                    child: const Text('重试'),
                  ),
                ],
              ),
            )
          else if (_items.isEmpty)
            const XCardPanel(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    '没有找到符合条件的玩法规则。',
                    style: TextStyle(color: XCardColors.muted),
                  ),
                ),
              ),
            )
          else ...[
            for (final entry in _items) ...[
              _buildRuleCard(entry),
              const SizedBox(height: 10),
            ],
            if (canLoadMore)
              Center(
                child: OutlinedButton(
                  onPressed: () => _load(reset: false),
                  child: Text('加载更多（已显示 ${_items.length}/$_total）'),
                ),
              )
            else if (_loadingMore)
              const Padding(
                padding: EdgeInsets.all(14),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildRuleCard(CommunityRuleEntry entry) {
    return XCardPanel(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              XCardBadge(
                entry.isOfficial ? '官方预设' : '社区玩法',
                tone: entry.isOfficial ? XBadgeTone.gold : XBadgeTone.accent,
                icon: entry.isOfficial
                    ? Icons.verified_rounded
                    : Icons.auto_awesome_rounded,
                compact: true,
              ),
              XCardBadge(
                '${entry.minPlayers}-${entry.maxPlayers} 人',
                compact: true,
              ),
              XCardBadge(
                timerLabel(entry.ruleDefinition),
                tone: XBadgeTone.gold,
                compact: true,
              ),
              XCardBadge(
                entry.judgingMode == 'manual_judge' ? '人工表决' : '自动判定',
                tone: entry.judgingMode == 'manual_judge'
                    ? XBadgeTone.gold
                    : XBadgeTone.neutral,
                compact: true,
              ),
              if (entry.dealingMode == 'manual_draw')
                const XCardBadge(
                  '人工摸牌',
                  tone: XBadgeTone.success,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            entry.name,
            style: const TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: XCardColors.text,
            ),
          ),
          if (entry.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              entry.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                color: XCardColors.secondary,
              ),
            ),
          ],
          if (entry.tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: entry.tags
                  .map(
                    (t) => Text(
                      '#$t',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: XCardColors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: entry.authorProfileId == null
                      ? null
                      : () => showPlayerCardSheet(
                          context,
                          appState: app,
                          profileId: entry.authorProfileId,
                          fallbackNickname: entry.author,
                        ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: entry.authorProfileId != null
                            ? XCardColors.accent
                            : XCardColors.muted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          entry.author.isEmpty ? 'Anonymous' : entry.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: entry.authorProfileId != null
                                ? XCardColors.accent
                                : XCardColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '♥ ${entry.likes}   ↓ ${entry.downloads}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: XCardColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => _like(entry),
                icon: const Icon(Icons.favorite_border_rounded, size: 15),
                label: Text('赞 (${entry.likes})'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => _showRuleDetailSheet(entry),
                child: const Text('详情'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => _fork(entry),
                child: const Text('二次编辑'),
              ),
              XPrimaryButton(
                label: '开房',
                icon: Icons.play_arrow_rounded,
                compact: true,
                onPressed: _busyAction || app.roomState != null
                    ? null
                    : () => _createRoomWithRule(entry),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
