import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../engine/pattern_matcher.dart';
import '../models/rule_model.dart';
import '../services/api_client.dart';
import '../services/app_state.dart';
import '../theme/xcard_theme.dart';

const _validTimeoutActions = {'auto_pass_or_play', 'auto_pass', 'notify_only'};

class RuleEditorScreen extends StatefulWidget {
  final XCardAppState appState;
  final ValueNotifier<Map<String, dynamic>?>? draftNotifier;
  final VoidCallback onCreatedRoom;

  const RuleEditorScreen({
    super.key,
    required this.appState,
    this.draftNotifier,
    required this.onCreatedRoom,
  });

  @override
  State<RuleEditorScreen> createState() => _RuleEditorScreenState();
}

class _RuleEditorScreenState extends State<RuleEditorScreen> {
  final _nameCtrl = TextEditingController();
  final _authorCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();
  final _initialHandCtrl = TextEditingController();
  final _bottomCardsCtrl = TextEditingController();
  final _turnSecCtrl = TextEditingController();
  final _bidSecCtrl = TextEditingController();
  final _jsonCtrl = TextEditingController();

  int _editorTab = 0; // 0 = visual, 1 = raw json
  String? _templateRuleId;
  RuleDefinition _baseRule = const RuleDefinition();
  int _minPlayers = 2;
  int _maxPlayers = 4;
  int _deckCount = 1;
  bool _includeJokers = true;

  String _dealingMode = 'auto_deal';
  bool _allowManualDraw = false;
  bool _allowDrawAnytime = true;

  bool _biddingEnabled = false;

  String _judgingMode = 'auto_judge';
  Set<String> _allowedPatterns = {...kDefaultPatterns};
  bool _bombBeatsNonBomb = true;
  bool _rocketBeatsAll = true;
  bool _allowPassWhenLeading = false;
  String _winCondition = 'empty_hand';
  Set<String> _voteVerdicts = {'win', 'eliminate'};

  bool _timingEnabled = true;
  String _timeoutAction = 'auto_pass_or_play';

  bool _busy = false;
  bool? _validationOk;
  String? _validationSummary;
  List<String> _validationErrors = const [];
  String? _jsonError;

  XCardAppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _loadFromMap(defaultRuleJson(), silent: true);
    widget.draftNotifier?.addListener(_onExternalDraft);
    _consumeInitialDraft();
  }

  @override
  void didUpdateWidget(RuleEditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draftNotifier != widget.draftNotifier) {
      oldWidget.draftNotifier?.removeListener(_onExternalDraft);
      widget.draftNotifier?.addListener(_onExternalDraft);
      _consumeInitialDraft();
    }
  }

  void _consumeInitialDraft() {
    final draft = widget.draftNotifier?.value;
    if (draft == null) return;
    _loadFromMap(draft, silent: true);
    widget.draftNotifier?.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _snack('已载入规则草稿，可自由修改倒计时与判定方式');
    });
  }

  void _onExternalDraft() {
    final draft = widget.draftNotifier?.value;
    if (draft == null) return;
    _loadFromMap(draft);
    widget.draftNotifier?.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _snack('已载入规则草稿，可自由修改倒计时与判定方式');
    });
  }

  @override
  void dispose() {
    widget.draftNotifier?.removeListener(_onExternalDraft);
    _nameCtrl.dispose();
    _authorCtrl.dispose();
    _descCtrl.dispose();
    _tagsCtrl.dispose();
    _initialHandCtrl.dispose();
    _bottomCardsCtrl.dispose();
    _turnSecCtrl.dispose();
    _bidSecCtrl.dispose();
    _jsonCtrl.dispose();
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

  void _loadFromMap(Map<String, dynamic> raw, {bool silent = false}) {
    final def = RuleDefinition.fromJson(raw);
    _baseRule = def;
    _nameCtrl.text = def.name.isEmpty ? '我的自定义玩法' : def.name;
    _authorCtrl.text = def.author.isEmpty
        ? (app.nickname.isEmpty ? '玩家' : app.nickname)
        : def.author;
    _descCtrl.text = def.description;
    _tagsCtrl.text = def.tags.join(', ');
    _minPlayers = def.minPlayers.clamp(2, 4);
    _maxPlayers = def.maxPlayers.clamp(_minPlayers, 4);
    _deckCount = def.deckCount.clamp(1, 2);
    _includeJokers = def.includeJokers;

    _dealingMode = def.dealing.mode;
    _initialHandCtrl.text = '${def.dealing.initialHandSize}';
    _bottomCardsCtrl.text = '${def.dealing.bottomCardsCount}';
    _allowManualDraw = def.dealing.allowManualDraw;
    _allowDrawAnytime = def.dealing.allowDrawAnytime;

    _biddingEnabled = def.bidding.enabled;

    _judgingMode = def.judging.mode;
    _allowedPatterns = def.judging.allowedPatterns.toSet();
    _bombBeatsNonBomb = def.judging.bombBeatsNonBomb;
    _rocketBeatsAll = def.judging.rocketBeatsAll;
    _allowPassWhenLeading = def.judging.allowPassWhenLeading;
    _winCondition = def.judging.winCondition;
    _voteVerdicts = def.judging.manualVoteVerdicts.toSet();

    _timingEnabled = def.timing.enabled;
    _turnSecCtrl.text = '${def.timing.turnSeconds}';
    _bidSecCtrl.text = '${def.timing.bidSeconds}';
    _timeoutAction = _validTimeoutActions.contains(def.timing.timeoutAction)
        ? def.timing.timeoutAction
        : 'auto_pass_or_play';

    _validationOk = null;
    _validationSummary = null;
    _validationErrors = const [];
    _jsonError = null;
    _syncJsonFromForm();
    if (!silent && mounted) setState(() {});
  }

  Map<String, dynamic> _buildRuleJson() {
    final initHand = (int.tryParse(_initialHandCtrl.text.trim()) ?? 13).clamp(
      0,
      108,
    );
    final bottom = (int.tryParse(_bottomCardsCtrl.text.trim()) ?? 0).clamp(
      0,
      108,
    );
    final turnSec = (int.tryParse(_turnSecCtrl.text.trim()) ?? 30).clamp(
      5,
      300,
    );
    final bidSec = (int.tryParse(_bidSecCtrl.text.trim()) ?? 15).clamp(5, 120);
    final tags = _tagsCtrl.text
        .split(RegExp(r'[,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final effectiveBidding = _dealingMode == 'auto_deal' && _biddingEnabled;
    final effectiveWinCondition = _judgingMode == 'manual_judge'
        ? 'manual_vote'
        : (_winCondition == 'team_empty_hand' && !effectiveBidding)
        ? 'empty_hand'
        : (_winCondition == 'manual_vote' ? 'empty_hand' : _winCondition);

    final def = RuleDefinition(
      schemaVersion: _baseRule.schemaVersion,
      id: null,
      name: _nameCtrl.text.trim().isEmpty ? '我的新玩法' : _nameCtrl.text.trim(),
      author: _authorCtrl.text.trim().isEmpty
          ? (app.nickname.isEmpty ? 'Anonymous' : app.nickname)
          : _authorCtrl.text.trim(),
      description: _descCtrl.text.trim(),
      tags: tags,
      minPlayers: _minPlayers,
      maxPlayers: _maxPlayers < _minPlayers ? _minPlayers : _maxPlayers,
      deckCount: _deckCount,
      includeJokers: _includeJokers,
      rankOrder: _baseRule.rankOrder,
      dealing: DealingConfig(
        mode: _dealingMode,
        initialHandSize: initHand,
        bottomCardsCount: bottom,
        drawLimitPerTurn: _baseRule.dealing.drawLimitPerTurn,
        allowManualDraw: _dealingMode == 'manual_draw' || _allowManualDraw,
        allowDrawAnytime: _allowDrawAnytime,
        drawOnTurnEnd: _baseRule.dealing.drawOnTurnEnd,
        reshuffleDiscardWhenEmpty: _baseRule.dealing.reshuffleDiscardWhenEmpty,
      ),
      bidding: BiddingConfig(
        enabled: effectiveBidding,
        mode: _baseRule.bidding.mode,
        maxScore: _baseRule.bidding.maxScore,
        giveBottomCardsToWinner: _baseRule.bidding.giveBottomCardsToWinner,
        winnerLeadsFirst: _baseRule.bidding.winnerLeadsFirst,
      ),
      judging: JudgingConfig(
        mode: _judgingMode,
        allowedPatterns: _allowedPatterns.isEmpty
            ? const ['single']
            : _allowedPatterns.toList(),
        straightMinLength: _baseRule.judging.straightMinLength,
        doubleStraightMinPairs: _baseRule.judging.doubleStraightMinPairs,
        straightMaxKind: _baseRule.judging.straightMaxKind,
        bombBeatsNonBomb: _bombBeatsNonBomb,
        rocketBeatsAll: _rocketBeatsAll,
        allowPassWhenLeading: _allowPassWhenLeading,
        winCondition: effectiveWinCondition,
        manualVoteVerdicts: _voteVerdicts.isEmpty
            ? const ['win', 'eliminate']
            : _voteVerdicts.toList(),
        manualTurnFreePlay: _judgingMode == 'manual_judge',
        turnEnforced: _judgingMode != 'manual_judge',
        revealHandsOnFinish: _baseRule.judging.revealHandsOnFinish,
      ),
      timing: TimingConfig(
        enabled: _timingEnabled,
        turnSeconds: turnSec,
        bidSeconds: bidSec,
        timeoutAction: _validTimeoutActions.contains(_timeoutAction)
            ? _timeoutAction
            : 'auto_pass_or_play',
        locked: false,
      ),
    );
    return def.toJson();
  }

  void _syncJsonFromForm() {
    const encoder = JsonEncoder.withIndent('  ');
    _jsonCtrl.text = encoder.convert(_buildRuleJson());
    _jsonError = null;
  }

  Map<String, dynamic>? _currentRuleJson() {
    if (_editorTab == 0) {
      _syncJsonFromForm();
      return _buildRuleJson();
    }
    try {
      final parsed = jsonDecode(_jsonCtrl.text);
      if (parsed is! Map<String, dynamic>) {
        setState(() => _jsonError = '顶层必须是 JSON 对象');
        return null;
      }
      setState(() => _jsonError = null);
      return parsed;
    } on FormatException catch (e) {
      setState(() => _jsonError = 'JSON 语法错误：${e.message}');
      return null;
    }
  }

  Future<void> _validate() async {
    final payload = _currentRuleJson();
    if (payload == null) return;
    setState(() => _busy = true);
    try {
      final res = await app.api.validateRule(payload);
      if (!mounted) return;
      final valid = res['valid'] == true;
      final errs = _formatValidationErrors(res['errors']);
      setState(() {
        _validationOk = valid;
        _validationErrors = errs;
        _validationSummary = valid
            ? '✓ 规则校验通过，可以直接开房或发布到社区！'
            : '✗ 发现 ${errs.length} 项配置问题';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final errs = _formatValidationErrors(e.errors);
      setState(() {
        _validationOk = false;
        _validationErrors = errs;
        _validationSummary = errs.isNotEmpty
            ? '✗ 发现 ${errs.length} 项规则配置问题'
            : '✗ ${e.message}';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _validationOk = false;
        _validationSummary = '校验请求失败：$e';
        _validationErrors = const [];
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<String> _formatValidationErrors(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((item) {
      if (item is Map) {
        final loc = item['loc'] is List
            ? (item['loc'] as List).join('.')
            : '';
        final msg = item['msg']?.toString() ?? item.toString();
        return loc.isNotEmpty ? '$loc：$msg' : msg;
      }
      return '$item';
    }).toList();
  }

  Future<void> _publish() async {
    final payload = _currentRuleJson();
    if (payload == null) return;
    setState(() => _busy = true);
    try {
      final entry = await app.publishRule({'rule_definition': payload});
      await app.refreshRules();
      if (!mounted) return;
      setState(() {
        _validationOk = true;
        _validationSummary = '✦ 已成功发布到社区：「${entry.name}」';
        _validationErrors = const [];
      });
      _snack('规则「${entry.name}」已发布到社区！');
    } on Object catch (e) {
      _snack('发布失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createTrialRoom() async {
    if (app.roomState != null) {
      _snack('当前已在房间中，请先离开当前房间再试玩', isError: true);
      return;
    }
    final payload = _currentRuleJson();
    if (payload == null) return;
    setState(() => _busy = true);
    try {
      await app.createRoom({'rule_definition': payload});
      if (!mounted) return;
      _snack('已使用当前自定义规则创建房间！');
      widget.onCreatedRoom();
    } on Object catch (e) {
      _snack('开房试玩失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final effectiveTemplate = app.rules.any((r) => r.id == _templateRuleId)
            ? _templateRuleId
            : app.rules.firstOrNull?.id;

        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
          children: [
            // Header + Template Loader
            XCardPanel(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const XCardEyebrow('RULE WORKSHOP · 规则工坊'),
                  const SizedBox(height: 4),
                  const Text(
                    '自由设计卡牌玩法',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '自由组合发牌、人工摸牌、自动/表决判定、牌型与倒计时；完成后可一键发布社区或开房试玩。',
                    style: TextStyle(
                      fontSize: 12,
                      color: XCardColors.secondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (app.rules.isNotEmpty)
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('tmpl-$effectiveTemplate-${app.rules.length}'),
                            initialValue: effectiveTemplate,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: '从已有模板载入',
                            ),
                            items: app.rules
                                .map(
                                  (r) => DropdownMenuItem(
                                    value: r.id,
                                    child: Text(
                                      '${r.isOfficial ? "★ " : ""}${r.name}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setState(() => _templateRuleId = v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: effectiveTemplate == null
                              ? null
                              : () {
                                  final hit = app.rules
                                      .where((r) => r.id == effectiveTemplate)
                                      .firstOrNull;
                                  if (hit == null) return;
                                  final map = hit.ruleDefinition.toJson();
                                  map['id'] = null;
                                  if (hit.isOfficial) {
                                    map['name'] = '${hit.name} (自定义)';
                                  }
                                  if (map['timing'] is Map) {
                                    map['timing'] = {
                                      ...(map['timing'] as Map),
                                      'locked': false,
                                    };
                                  }
                                  _loadFromMap(map);
                                  _snack('已载入模板「${hit.name}」');
                                },
                          child: const Text('载入'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(
                          value: 0,
                          icon: Icon(Icons.tune_rounded, size: 16),
                          label: Text('可视化编辑'),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: Icon(Icons.code_rounded, size: 16),
                          label: Text('JSON 源码'),
                        ),
                      ],
                      selected: {_editorTab},
                      onSelectionChanged: (set) {
                        final next = set.first;
                        if (next == 1 && _editorTab == 0) {
                          _syncJsonFromForm();
                        }
                        setState(() => _editorTab = next);
                      },
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            if (_editorTab == 0)
              ..._buildVisualSections()
            else
              _buildRawJsonSection(),

            if (_validationSummary != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _validationOk == true
                      ? XCardColors.foam
                      : XCardColors.blush,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _validationOk == true
                        ? XCardColors.mintBorder
                        : XCardColors.dangerBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _validationSummary!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _validationOk == true
                            ? XCardColors.valid
                            : XCardColors.danger,
                      ),
                    ),
                    for (final err in _validationErrors)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• $err',
                          style: const TextStyle(
                            fontSize: 12,
                            color: XCardColors.danger,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),

            // Bottom Actions Panel
            XCardPanel(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _validate,
                          icon: const Icon(Icons.verified_outlined, size: 17),
                          label: const Text('校验规则'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _publish,
                          icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                          label: const Text('发布到社区'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  XPrimaryButton(
                    label: app.roomState != null
                        ? '请先离开当前房间后再试玩'
                        : '直接开房试玩',
                    icon: Icons.play_circle_outline_rounded,
                    expand: true,
                    loading: _busy,
                    onPressed: _busy || app.roomState != null
                        ? null
                        : _createTrialRoom,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _buildVisualSections() {
    return [
      // 1. Basic Info
      XCardPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const XCardEyebrow('01 / 基本信息'),
            const SizedBox(height: 10),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: '规则名称'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _authorCtrl,
              decoration: const InputDecoration(labelText: '作者'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _descCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '玩法简介',
                hintText: '简述发牌方式、获胜条件和特色规则',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tagsCtrl,
              decoration: const InputDecoration(
                labelText: '标签（逗号分隔）',
                hintText: '例如：聚会, 人工表决, 速战',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 2. Players & Deck
      XCardPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const XCardEyebrow('02 / 人数与牌堆'),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('minp-$_minPlayers'),
                    initialValue: _minPlayers,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '最少人数'),
                    items: const [2, 3, 4]
                        .map((n) => DropdownMenuItem(value: n, child: Text('$n 人')))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _minPlayers = v;
                        if (_maxPlayers < v) _maxPlayers = v;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('maxp-$_maxPlayers-$_minPlayers'),
                    initialValue: _maxPlayers,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '最多人数'),
                    items: [for (int n = _minPlayers; n <= 4; n++) n]
                        .map((n) => DropdownMenuItem(value: n, child: Text('$n 人')))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _maxPlayers = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              key: ValueKey('decks-$_deckCount'),
              initialValue: _deckCount,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '扑克副数'),
              items: const [1, 2]
                  .map((n) => DropdownMenuItem(value: n, child: Text('$n 副扑克')))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _deckCount = v);
              },
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('包含大小王'),
              value: _includeJokers,
              onChanged: (v) => setState(() => _includeJokers = v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 3. Dealing & Bidding
      XCardPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const XCardEyebrow('03 / 发牌与叫分'),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('deal-$_dealingMode'),
              initialValue: _dealingMode,
              decoration: const InputDecoration(labelText: '发牌模式'),
              items: const [
                DropdownMenuItem(value: 'auto_deal', child: Text('自动发牌')),
                DropdownMenuItem(value: 'manual_draw', child: Text('人工摸牌 / 自由牌堆')),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _dealingMode = v;
                  if (v == 'manual_draw') {
                    _allowManualDraw = true;
                    _biddingEnabled = false;
                    if (_winCondition == 'team_empty_hand') {
                      _winCondition = 'empty_hand';
                    }
                  }
                });
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _initialHandCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '初始手牌张数'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _bottomCardsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '底牌张数'),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('允许局中人工摸牌'),
              value: _allowManualDraw,
              onChanged: (v) => setState(() => _allowManualDraw = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('开启叫地主抢分阶段'),
              subtitle: _dealingMode == 'manual_draw'
                  ? const Text('仅自动发牌模式可开启叫分')
                  : null,
              value: _dealingMode == 'auto_deal' && _biddingEnabled,
              onChanged: _dealingMode == 'manual_draw'
                  ? null
                  : (v) => setState(() {
                      _biddingEnabled = v;
                      if (!v && _winCondition == 'team_empty_hand') {
                        _winCondition = 'empty_hand';
                      }
                    }),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 4. Judging & Allowed Patterns
      XCardPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const XCardEyebrow('04 / 判定与牌型'),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('judge-$_judgingMode'),
              initialValue: _judgingMode,
              decoration: const InputDecoration(labelText: '判定模式'),
              items: const [
                DropdownMenuItem(value: 'auto_judge', child: Text('系统自动判定')),
                DropdownMenuItem(
                  value: 'manual_judge',
                  child: Text('人工判定（全员一致表决胜/淘汰）'),
                ),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _judgingMode = v;
                  if (v == 'manual_judge') {
                    _winCondition = 'manual_vote';
                  } else if (_winCondition == 'manual_vote') {
                    _winCondition = _biddingEnabled && _dealingMode == 'auto_deal'
                        ? 'team_empty_hand'
                        : 'empty_hand';
                  }
                });
              },
            ),
            const SizedBox(height: 10),
            if (_judgingMode == 'manual_judge') ...[
              const Text(
                '表决选项',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: XCardColors.secondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: ['win', 'eliminate'].map((v) {
                  final on = _voteVerdicts.contains(v);
                  return FilterChip(
                    label: Text(v == 'win' ? '允许表决获胜' : '允许表决淘汰'),
                    selected: on,
                    onSelected: (checked) {
                      setState(() {
                        if (checked) {
                          _voteVerdicts.add(v);
                        } else if (_voteVerdicts.length > 1) {
                          _voteVerdicts.remove(v);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
            ] else ...[
              DropdownButtonFormField<String>(
                key: ValueKey('wincond-$_winCondition-$_biddingEnabled-$_dealingMode'),
                initialValue:
                    _winCondition == 'team_empty_hand' &&
                        _biddingEnabled &&
                        _dealingMode == 'auto_deal'
                    ? 'team_empty_hand'
                    : 'empty_hand',
                isExpanded: true,
                decoration: const InputDecoration(labelText: '获胜条件'),
                items: [
                  const DropdownMenuItem(
                    value: 'empty_hand',
                    child: Text('最先出完手牌获胜（个人）'),
                  ),
                  if (_biddingEnabled && _dealingMode == 'auto_deal')
                    const DropdownMenuItem(
                      value: 'team_empty_hand',
                      child: Text('地主/农民阵营先出完获胜'),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _winCondition = v);
                },
              ),
              const SizedBox(height: 10),
              const Text(
                '允许牌型',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: XCardColors.secondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [...kDefaultPatterns, 'any'].map((p) {
                  final on = _allowedPatterns.contains(p);
                  return FilterChip(
                    label: Text(
                      kPatternLabels[p] ?? p,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: on,
                    onSelected: (checked) {
                      setState(() {
                        if (checked) {
                          _allowedPatterns.add(p);
                        } else if (_allowedPatterns.length > 1) {
                          _allowedPatterns.remove(p);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('炸弹可压过所有普通牌型'),
                value: _bombBeatsNonBomb,
                onChanged: (v) => setState(() => _bombBeatsNonBomb = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('王炸最大'),
                value: _rocketBeatsAll,
                onChanged: (v) => setState(() => _rocketBeatsAll = v),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 5. Timing Config (Always editable in custom rules)
      XCardPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const XCardEyebrow('05 / 回合倒计时（自定义可编辑）'),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用回合倒计时'),
              value: _timingEnabled,
              onChanged: (v) => setState(() => _timingEnabled = v),
            ),
            if (_timingEnabled) ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _turnSecCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '出牌限时（秒）',
                        hintText: '5–180',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _bidSecCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '叫分限时（秒）',
                        hintText: '5–120',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: ValueKey('timeout-$_timeoutAction'),
                initialValue: _validTimeoutActions.contains(_timeoutAction)
                    ? _timeoutAction
                    : 'auto_pass_or_play',
                isExpanded: true,
                decoration: const InputDecoration(labelText: '超时处理策略'),
                items: const [
                  DropdownMenuItem(
                    value: 'auto_pass_or_play',
                    child: Text('自动过牌 / 领出最小牌'),
                  ),
                  DropdownMenuItem(value: 'auto_pass', child: Text('自动过牌')),
                  DropdownMenuItem(
                    value: 'notify_only',
                    child: Text('仅提醒，不强制代打'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _timeoutAction = v);
                },
              ),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _buildRawJsonSection() {
    return XCardPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: XCardEyebrow('RAW JSON EDITOR'),
              ),
              TextButton(
                onPressed: () {
                  final map = _currentRuleJson();
                  if (map != null) {
                    _loadFromMap(map);
                    _snack('已同步到可视化表单');
                  }
                },
                child: const Text('应用到表单'),
              ),
            ],
          ),
          if (_jsonError != null) ...[
            const SizedBox(height: 6),
            Text(
              _jsonError!,
              style: const TextStyle(
                fontSize: 12,
                color: XCardColors.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _jsonCtrl,
            maxLines: 18,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.45,
            ),
            decoration: const InputDecoration(
              alignLabelWithHint: true,
              hintText: '{ "name": "...", ... }',
            ),
          ),
        ],
      ),
    );
  }
}
