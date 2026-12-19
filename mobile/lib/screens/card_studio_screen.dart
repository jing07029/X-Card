import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../models/card_model.dart';
import '../services/app_state.dart';
import '../theme/xcard_theme.dart';
import '../widgets/playing_card.dart';

const _kindLabels = {
  'A': 'A · 尖',
  '2': '2',
  '3': '3',
  '4': '4',
  '5': '5',
  '6': '6',
  '7': '7',
  '8': '8',
  '9': '9',
  '10': '10',
  'J': 'J · 杰克',
  'Q': 'Q · 王后',
  'K': 'K · 国王',
  'SJ': '小王',
  'BJ': '大王',
};

class CardStudioScreen extends StatefulWidget {
  final XCardAppState appState;

  const CardStudioScreen({super.key, required this.appState});

  @override
  State<CardStudioScreen> createState() => _CardStudioScreenState();
}

class _CardStudioScreenState extends State<CardStudioScreen> {
  final _picker = ImagePicker();
  String? _selectedPackId;
  String _selectedKind = 'A';
  bool _showGuides = false;
  bool _busy = false;
  String? _uploadingKind;

  XCardAppState get app => widget.appState;

  CardFacePack? _activePack() {
    if (app.packs.isEmpty) return null;
    if (_selectedPackId != null) {
      final hit = app.packs.where((p) => p.id == _selectedPackId).firstOrNull;
      if (hit != null) return hit;
    }
    return app.packs.where((p) => p.id == app.packId).firstOrNull ??
        app.packs.first;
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

  Future<void> _refresh() async {
    try {
      await app.refreshPacks();
    } on Object catch (e) {
      _snack('刷新卡面套装失败：$e', isError: true);
    }
  }

  Future<void> _createPackDialog() async {
    final result = await showDialog<({String name, String author})>(
      context: context,
      builder: (_) => _CreatePackDialog(
        defaultAuthor: app.nickname.isEmpty ? '玩家' : app.nickname,
      ),
    );
    if (result == null || !mounted) return;
    if (result.name.isEmpty) {
      _snack('请输入卡包名称', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final pack = await app.api.createPack(
        result.name,
        result.author.isEmpty ? 'Anonymous' : result.author,
      );
      await app.refreshPacks();
      if (!mounted) return;
      setState(() => _selectedPackId = pack.id);
      _snack('已创建卡包「${pack.name}」，现在可以上传 15 种卡面');
    } on Object catch (e) {
      _snack('创建卡包失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deletePack(CardFacePack pack) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除自定义卡包？'),
        content: Text('确定删除「${pack.name}」及其所有自定义卡面吗？此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: XCardColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await app.api.deletePack(pack.id);
      if (app.packId == pack.id) {
        app.equipPack('base');
      }
      await app.refreshPacks();
      if (!mounted) return;
      setState(() => _selectedPackId = 'base');
      _snack('已删除卡包「${pack.name}」');
    } on Object catch (e) {
      _snack('删除失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uploadFace(CardFacePack pack, String kind) async {
    if (pack.isBuiltin || _busy) return;
    setState(() {
      _busy = true;
      _uploadingKind = kind;
    });
    try {
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 92,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      await app.api.uploadFace(pack.id, kind, bytes, file.name);
      await app.refreshPacks();
      if (!mounted) return;
      _snack('已更新「${_kindLabels[kind] ?? kind}」的全铺满卡面');
    } on Object catch (e) {
      _snack('上传卡面失败：$e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _uploadingKind = null;
        });
      }
    }
  }

  Future<void> _resetFace(CardFacePack pack, String kind) async {
    if (pack.isBuiltin) return;
    setState(() {
      _busy = true;
      _uploadingKind = kind;
    });
    try {
      await app.api.deleteFace(pack.id, kind);
      await app.refreshPacks();
      if (!mounted) return;
      _snack('已将「${_kindLabels[kind] ?? kind}」恢复为基础默认卡面');
    } on Object catch (e) {
      _snack('重置卡面失败：$e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _uploadingKind = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final pack = _activePack();
        final isJoker = _selectedKind == 'SJ' || _selectedKind == 'BJ';

        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
            children: [
              // Heading & Create Pack CTA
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
                              XCardEyebrow('CARD FACE STUDIO'),
                              SizedBox(height: 4),
                              Text(
                                '卡面工坊',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _createPackDialog,
                          icon: const Icon(Icons.add_rounded, size: 17),
                          label: const Text('新建卡包'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '支持自定义全部 15 种牌面（A–K、小王、大王）。图案全铺满卡面，仅在对角牌号区域柔滑淡化，既赏画又不遮挡读牌。',
                      style: TextStyle(
                        fontSize: 12,
                        color: XCardColors.secondary,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Pack selector chips
                    if (app.packs.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          '尚未加载到卡面套装，请先连接服务器或下拉刷新。',
                          style: TextStyle(color: XCardColors.muted),
                        ),
                      )
                    else
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: app.packs.map((item) {
                            final selected = item.id == pack?.id;
                            final equipped = item.id == app.packId;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                selected: selected,
                                onSelected: (_) =>
                                    setState(() => _selectedPackId = item.id),
                                label: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (item.isBuiltin) ...[
                                      const Icon(
                                        Icons.auto_awesome_rounded,
                                        size: 13,
                                        color: XCardColors.amber,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Text(item.name),
                                    if (equipped) ...[
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.check_circle_rounded,
                                        size: 13,
                                        color: XCardColors.mint,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),

                    if (pack != null) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (pack.isBuiltin)
                            const XCardBadge(
                              '官方立绘 · 只读',
                              tone: XBadgeTone.gold,
                              icon: Icons.verified_rounded,
                            )
                          else
                            XCardBadge(
                              '自定义 · 已上传 ${pack.faces.length}/15',
                              tone: XBadgeTone.accent,
                            ),
                          if (pack.id == app.packId)
                            const XCardBadge(
                              '当前已装备',
                              tone: XBadgeTone.success,
                              icon: Icons.check_rounded,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: XPrimaryButton(
                              label: pack.id == app.packId
                                  ? '已装备这套卡面'
                                  : '装备这套卡面',
                              icon: Icons.style_rounded,
                              compact: true,
                              expand: true,
                              onPressed: pack.id == app.packId
                                  ? null
                                  : () {
                                      app.equipPack(pack.id);
                                      _snack('已装备卡面套装「${pack.name}」');
                                    },
                            ),
                          ),
                          if (!pack.isBuiltin) ...[
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: XCardColors.danger,
                                side: const BorderSide(
                                  color: XCardColors.dangerBorder,
                                ),
                                minimumSize: const Size(0, 36),
                              ),
                              onPressed: _busy ? null : () => _deletePack(pack),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 16,
                              ),
                              label: const Text('删除'),
                            ),
                          ],
                        ],
                      ),
                      if (pack.isBuiltin) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: XCardColors.ice,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            '官方预设卡面（含基础款与 Gemini 星空猫娘）为只读展示；点击右上角「新建卡包」即可自由上传自己的 15 种全铺满卡面。',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: XCardColors.secondary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),

              if (pack != null) ...[
                const SizedBox(height: 12),

                // 4-Suit Full-Bleed Inspector
                XCardPanel(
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
                                const XCardEyebrow('FULL-BLEED INSPECTOR'),
                                const SizedBox(height: 3),
                                Text(
                                  '细览：${_kindLabels[_selectedKind] ?? _selectedKind}',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '淡化参考线',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: XCardColors.secondary,
                                ),
                              ),
                              Switch(
                                value: _showGuides,
                                onChanged: (v) =>
                                    setState(() => _showGuides = v),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (isJoker)
                        Center(
                          child: PlayingCardWidget(
                            card: previewCard(_selectedKind, 'joker'),
                            baseUrl: app.serverUrl,
                            facesMap: pack.faces,
                            width: 118,
                            showGuides: _showGuides,
                          ),
                        )
                      else
                        Row(
                          children: const [
                            'spades',
                            'hearts',
                            'clubs',
                            'diamonds',
                          ]
                              .map(
                                (suit) => Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 3,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: PlayingCardWidget(
                                        card: previewCard(_selectedKind, suit),
                                        baseUrl: app.serverUrl,
                                        facesMap: pack.faces,
                                        width: 72,
                                        showGuides: _showGuides,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      if (!pack.isBuiltin) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: XPrimaryButton(
                                label: _uploadingKind == _selectedKind
                                    ? '上传中...'
                                    : '从相册上传 $_selectedKind 卡面',
                                icon: Icons.photo_library_outlined,
                                compact: true,
                                expand: true,
                                loading: _uploadingKind == _selectedKind,
                                onPressed: _busy
                                    ? null
                                    : () => _uploadFace(pack, _selectedKind),
                              ),
                            ),
                            if (pack.faces.containsKey(_selectedKind)) ...[
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => _resetFace(pack, _selectedKind),
                                child: const Text('恢复默认'),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // 15-Kind Full Grid
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '全部 15 种牌面（点按切换细览）',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: XCardColors.secondary,
                    ),
                  ),
                ),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: kCardKinds.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: pack.isBuiltin ? 0.64 : 0.54,
                  ),
                  itemBuilder: (ctx, index) {
                    final kind = kCardKinds[index];
                    final inspecting = kind == _selectedKind;
                    final hasCustom = pack.faces.containsKey(kind);
                    final suit = (kind == 'SJ' || kind == 'BJ')
                        ? 'joker'
                        : (index.isOdd ? 'hearts' : 'spades');

                    return InkWell(
                      onTap: () => setState(() => _selectedKind = kind),
                      borderRadius: BorderRadius.circular(14),
                      child: XCardPanel(
                        padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
                        borderRadius: 14,
                        borderColor: inspecting
                            ? XCardColors.sky
                            : XCardColors.line,
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    kind == 'SJ'
                                        ? '小王'
                                        : kind == 'BJ'
                                        ? '大王'
                                        : kind,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: XCardColors.accent,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: XCardBadge(
                                    pack.isBuiltin
                                        ? (pack.id == 'base' ? '基础' : '立绘')
                                        : (hasCustom ? '自定义' : '默认'),
                                    tone: pack.isBuiltin && pack.id != 'base'
                                        ? XBadgeTone.gold
                                        : hasCustom
                                        ? XBadgeTone.success
                                        : XBadgeTone.neutral,
                                    compact: true,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Expanded(
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: PlayingCardWidget(
                                    card: previewCard(kind, suit),
                                    baseUrl: app.serverUrl,
                                    facesMap: pack.faces,
                                    width: 68,
                                    showGuides: _showGuides,
                                  ),
                                ),
                              ),
                            ),
                            if (!pack.isBuiltin) ...[
                              const SizedBox(height: 4),
                              SizedBox(
                                height: 26,
                                width: double.infinity,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: Size.zero,
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => _uploadFace(pack, kind),
                                  child: Text(
                                    _uploadingKind == kind ? '上传中' : '更换图片',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _CreatePackDialog extends StatefulWidget {
  final String defaultAuthor;
  const _CreatePackDialog({required this.defaultAuthor});

  @override
  State<_CreatePackDialog> createState() => _CreatePackDialogState();
}

class _CreatePackDialogState extends State<_CreatePackDialog> {
  final _nameCtrl = TextEditingController();
  late final TextEditingController _authorCtrl;

  @override
  void initState() {
    super.initState();
    _authorCtrl = TextEditingController(text: widget.defaultAuthor);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _authorCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新建自定义卡面套装'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            maxLength: 32,
            decoration: const InputDecoration(
              labelText: '卡包名称',
              hintText: '例如：星河手绘扑克',
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _authorCtrl,
            maxLength: 24,
            decoration: const InputDecoration(
              labelText: '作者署名',
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            name: _nameCtrl.text.trim(),
            author: _authorCtrl.text.trim(),
          )),
          child: const Text('创建'),
        ),
      ],
    );
  }
}
