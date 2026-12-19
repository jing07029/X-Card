import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../models/profile_model.dart';
import '../services/app_state.dart';
import '../theme/xcard_theme.dart';
import '../widgets/player_avatar.dart';

class ProfileScreen extends StatefulWidget {
  final XCardAppState appState;

  const ProfileScreen({super.key, required this.appState});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _picker = ImagePicker();
  final _nicknameCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();

  String _favoritePackId = 'base';
  bool _dirty = false;
  int _draftRevision = 0;
  bool _busy = false;
  String _syncedOrigin = '';
  int _syncedSeq = -1;
  String? _syncedProfileId;
  PlayerProfile? _syncedProfile;

  XCardAppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    app.addListener(_onStateChanged);
    _syncFromProfile(force: true);
  }

  @override
  void didUpdateWidget(ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onStateChanged);
      widget.appState.addListener(_onStateChanged);
      _syncFromProfile(force: true);
    }
  }

  void _onStateChanged() {
    if (!mounted) return;
    final serverChanged = _syncedOrigin != app.serverUrl;
    final profileSwitched = _syncedProfileId != app.profile?.id;
    final profileUpdated = !identical(_syncedProfile, app.profile) ||
        _syncedSeq != app.profileSeq;
    if (serverChanged || profileSwitched || (!_dirty && profileUpdated)) {
      _syncFromProfile(force: serverChanged || profileSwitched);
    }
    setState(() {});
  }

  void _syncFromProfile({bool force = false}) {
    final p = app.profile;
    _syncedOrigin = app.serverUrl;
    _syncedSeq = app.profileSeq;
    _syncedProfileId = p?.id;
    _syncedProfile = p;
    if (force) _dirty = false;
    if (!_dirty) {
      _nicknameCtrl.text = p?.nickname ?? app.nickname;
      _titleCtrl.text = p?.title ?? '';
      _bioCtrl.text = p?.bio ?? '';
      _favoritePackId = p?.favoritePackId ?? app.packId;
    }
  }

  @override
  void dispose() {
    app.removeListener(_onStateChanged);
    _nicknameCtrl.dispose();
    _titleCtrl.dispose();
    _bioCtrl.dispose();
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

  Future<void> _refresh() async {
    try {
      await app.loadProfile();
    } on Object catch (e) {
      _snack('刷新档案失败：$e', isError: true);
    }
  }

  Future<void> _saveProfile() async {
    final nick = _nicknameCtrl.text.trim();
    if (nick.isEmpty) {
      _snack('昵称不能为空', isError: true);
      return;
    }
    final saveRev = _draftRevision;
    final packToSave = app.packs.any((e) => e.id == _favoritePackId)
        ? _favoritePackId
        : (app.packs.firstOrNull?.id ?? 'base');
    setState(() => _busy = true);
    try {
      await app.updateProfile({
        'nickname': nick,
        'title': _titleCtrl.text.trim(),
        'bio': _bioCtrl.text.trim(),
        'favorite_pack_id': packToSave,
      });
      if (!mounted) return;
      setState(() {
        if (_draftRevision == saveRev) {
          _dirty = false;
          _syncedSeq = app.profileSeq;
          _syncedProfile = app.profile;
        }
      });
      _snack('个人主页已保存');
    } on Object catch (e) {
      _snack('保存失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        imageQuality: 90,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      await app.uploadAvatar(bytes, file.name);
      if (!mounted) return;
      _snack('自定义头像已上传');
    } on Object catch (e) {
      _snack('上传头像失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectPresetAvatar(String presetKey) async {
    setState(() => _busy = true);
    try {
      await app.updateProfile({'avatar_url': 'preset:$presetKey'});
      if (!mounted) return;
      _snack('已切换预设头像');
    } on Object catch (e) {
      _snack('更新头像失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAvatar() async {
    setState(() => _busy = true);
    try {
      await app.deleteAvatar();
      if (!mounted) return;
      _snack('已清除头像');
    } on Object catch (e) {
      _snack('清除头像失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetAuthIdentity() async {
    setState(() => _busy = true);
    try {
      await app.resetProfile();
      if (!mounted) return;
      _syncFromProfile(force: true);
      _snack('已重建本机牌桌档案（原有房间座位已保留）');
    } on Object catch (e) {
      _snack('重建档案失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = app.profile;
    final authErr = app.profileAuthError;
    final displayNick = p?.nickname.isNotEmpty == true
        ? p!.nickname
        : (app.nickname.isEmpty ? '玩家' : app.nickname);
    final effectivePackId = app.packs.any((e) => e.id == _favoritePackId)
        ? _favoritePackId
        : (app.packs.firstOrNull?.id ?? 'base');

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
        children: [
          if (authErr != null) ...[
            XCardPanel(
              color: XCardColors.blush,
              borderColor: XCardColors.dangerBorder,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    authErr,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: XCardColors.danger,
                    ),
                  ),
                  const SizedBox(height: 10),
                  XPrimaryButton(
                    label: '重建本机档案',
                    icon: Icons.refresh_rounded,
                    compact: true,
                    loading: _busy,
                    onPressed: _resetAuthIdentity,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Avatar & Identity Hero Card
          XCardPanel(
            gradient: XCardColors.arenaGradient,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PlayerAvatarWidget(
                      baseUrl: app.serverUrl,
                      avatarUrl: p?.avatarUrl,
                      nickname: displayNick,
                      size: 74,
                      highlight: true,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const XCardEyebrow('PLAYER PROFILE · 玩家主页'),
                          const SizedBox(height: 4),
                          Text(
                            displayNick,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if ((p?.title ?? '').isNotEmpty) ...[
                            const SizedBox(height: 4),
                            XCardBadge(
                              p!.title,
                              tone: XBadgeTone.gold,
                              compact: true,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    XPrimaryButton(
                      label: '上传相册头像',
                      icon: Icons.photo_camera_outlined,
                      compact: true,
                      loading: _busy,
                      onPressed: _pickAndUploadAvatar,
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                      ),
                      onPressed: _busy ? null : _clearAvatar,
                      child: const Text('清除头像'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  '快捷扑克预设头像',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: XCardColors.secondary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: kPresetAvatars.entries.map((entry) {
                    final selected = p?.avatarUrl == 'preset:${entry.key}';
                    return PlayerAvatarWidget(
                      baseUrl: app.serverUrl,
                      avatarUrl: 'preset:${entry.key}',
                      nickname: displayNick,
                      size: 40,
                      highlight: selected,
                      onTap: _busy ? null : () => _selectPresetAvatar(entry.key),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Stats Grid
          Row(
            children: [
              _StatTile(label: '对局场次', value: '${p?.gamesPlayed ?? 0}'),
              const SizedBox(width: 8),
              _StatTile(label: '获胜场次', value: '${p?.gamesWon ?? 0}'),
              const SizedBox(width: 8),
              _StatTile(
                label: '胜率',
                value: '${(p?.winRate ?? 0).round()}%',
              ),
              const SizedBox(width: 8),
              _StatTile(label: '发布规则', value: '${p?.rulesPublished ?? 0}'),
            ],
          ),

          const SizedBox(height: 12),

          // Editable Profile Form (with unsaved draft protection)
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
                          XCardEyebrow('EDIT PROFILE'),
                          SizedBox(height: 3),
                          Text(
                            '编辑个人资料',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_dirty)
                      const XCardBadge(
                        '有未保存修改',
                        tone: XBadgeTone.gold,
                        compact: true,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nicknameCtrl,
                  maxLength: 24,
                  decoration: const InputDecoration(
                    labelText: '玩家昵称',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {
                    _dirty = true;
                    _draftRevision++;
                  }),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _titleCtrl,
                  maxLength: 24,
                  decoration: const InputDecoration(
                    labelText: '个性称号',
                    hintText: '例如：星空猫娘厨 / 牌桌新星',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {
                    _dirty = true;
                    _draftRevision++;
                  }),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bioCtrl,
                  maxLines: 3,
                  maxLength: 160,
                  decoration: const InputDecoration(
                    labelText: '个人简介',
                    hintText: '写一句个性签名，展示在你的玩家名片中',
                  ),
                  onChanged: (_) => setState(() {
                    _dirty = true;
                    _draftRevision++;
                  }),
                ),
                const SizedBox(height: 10),
                if (app.packs.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    key: ValueKey('fav-pack-$effectivePackId-${app.packs.length}'),
                    initialValue: effectivePackId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '常用卡面套装'),
                    items: app.packs
                        .map(
                          (pack) => DropdownMenuItem(
                            value: pack.id,
                            child: Text(
                              pack.isBuiltin
                                  ? '${pack.name} (官方)'
                                  : pack.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _favoritePackId = v;
                          _dirty = true;
                          _draftRevision++;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                ],
                XPrimaryButton(
                  label: '保存个人档案',
                  icon: Icons.save_outlined,
                  expand: true,
                  loading: _busy,
                  onPressed: _saveProfile,
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Recent Match History
          XCardPanel(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const XCardEyebrow('RECENT MATCHES · 近期战绩'),
                const SizedBox(height: 4),
                Text(
                  '最近 ${p?.recentMatches.length ?? 0} 局记录',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                if (p == null || p.recentMatches.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        '完成第一局联机对局后，战绩将自动记录在这里。',
                        style: TextStyle(color: XCardColors.muted),
                      ),
                    ),
                  )
                else
                  ...p.recentMatches.take(20).map(
                    (m) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: XCardColors.bg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: XCardColors.line),
                      ),
                      child: Row(
                        children: [
                          XCardBadge(
                            m.result == 'win'
                                ? '胜'
                                : m.result == 'eliminated'
                                ? '淘汰'
                                : '负',
                            tone: m.result == 'win'
                                ? XBadgeTone.success
                                : m.result == 'eliminated'
                                ? XBadgeTone.danger
                                : XBadgeTone.neutral,
                            compact: true,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${m.ruleName} · #${m.roomCode}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (m.finishedAt.isNotEmpty)
                                  Text(
                                    m.finishedAt,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: XCardColors.muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          XCardBadge(
                            m.role == 'landlord'
                                ? '地主'
                                : m.role == 'peasant'
                                ? '农民'
                                : '玩家',
                            tone: m.role == 'landlord'
                                ? XBadgeTone.gold
                                : XBadgeTone.neutral,
                            compact: true,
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
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  const _StatTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: XCardPanel(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        borderRadius: 14,
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: XCardColors.accent,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: XCardColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
