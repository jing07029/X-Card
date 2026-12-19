import 'package:material_ui/material_ui.dart';

import '../models/profile_model.dart';
import '../services/app_state.dart';
import '../services/media_urls.dart';
import '../theme/xcard_theme.dart';

/// Renders custom WebP avatar, 6 built-in poker presets, or nickname monogram.
class PlayerAvatarWidget extends StatelessWidget {
  final String baseUrl;
  final String? avatarUrl;
  final String nickname;
  final double size;
  final bool highlight;
  final VoidCallback? onTap;

  const PlayerAvatarWidget({
    super.key,
    required this.baseUrl,
    this.avatarUrl,
    this.nickname = '玩',
    this.size = 40,
    this.highlight = false,
    this.onTap,
  });

  String get _initial {
    final trimmed = nickname.trim();
    if (trimmed.isEmpty) return '玩';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final resolved = resolveAvatarUrl(baseUrl, avatarUrl);
    final isPreset = resolved != null && resolved.startsWith('preset:');
    final presetGlyph = isPreset
        ? (kPresetAvatars[resolved.substring(7)] ?? '♠')
        : null;
    final isRedPreset = resolved == 'preset:heart' ||
        resolved == 'preset:diamond' ||
        resolved == 'preset:joker';

    Widget content;
    if (resolved != null && !isPreset) {
      content = ClipOval(
        child: Image.network(
          resolved,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _monogram(presetGlyph, isRedPreset),
        ),
      );
    } else {
      content = _monogram(presetGlyph, isRedPreset);
    }

    final avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFCFDAFD), XCardColors.ice],
        ),
        border: Border.all(
          color: highlight ? XCardColors.sky : XCardColors.lineStrong,
          width: highlight ? 2.2 : 1.2,
        ),
        boxShadow: highlight
            ? const [
                BoxShadow(
                  color: Color(0x404F6EF7),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: content,
    );

    if (onTap == null) return avatar;
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: avatar,
      ),
    );
  }

  Widget _monogram(String? glyph, bool isRed) {
    return Center(
      child: Text(
        glyph ?? _initial,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: size * (glyph != null ? 0.5 : 0.44),
          fontWeight: FontWeight.w700,
          color: isRed ? XCardColors.danger : XCardColors.accent,
        ),
      ),
    );
  }
}

/// Opens the clickable "玩家个人名片" profile sheet for any seat or author.
Future<void> showPlayerCardSheet(
  BuildContext context, {
  required XCardAppState appState,
  String? profileId,
  required String fallbackNickname,
  String? fallbackAvatarUrl,
  String fallbackTitle = '',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PlayerCardSheet(
      appState: appState,
      profileId: profileId,
      fallbackNickname: fallbackNickname,
      fallbackAvatarUrl: fallbackAvatarUrl,
      fallbackTitle: fallbackTitle,
    ),
  );
}

class _PlayerCardSheet extends StatefulWidget {
  final XCardAppState appState;
  final String? profileId;
  final String fallbackNickname;
  final String? fallbackAvatarUrl;
  final String fallbackTitle;

  const _PlayerCardSheet({
    required this.appState,
    required this.profileId,
    required this.fallbackNickname,
    required this.fallbackAvatarUrl,
    required this.fallbackTitle,
  });

  @override
  State<_PlayerCardSheet> createState() => _PlayerCardSheetState();
}

class _PlayerCardSheetState extends State<_PlayerCardSheet> {
  PlayerProfile? _profile;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.profileId;
    if (id == null || id.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched = await widget.appState.api.getProfile(id);
      if (!mounted) return;
      setState(() {
        _profile = fetched;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final name = p?.nickname.isNotEmpty == true
        ? p!.nickname
        : widget.fallbackNickname;
    final avatar = p?.avatarUrl ?? widget.fallbackAvatarUrl;
    final title = p?.title.isNotEmpty == true ? p!.title : widget.fallbackTitle;

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: XCardColors.line),
          boxShadow: const [
            BoxShadow(
              color: Color(0x2822305C),
              blurRadius: 30,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: XCardColors.lineStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                PlayerAvatarWidget(
                  baseUrl: widget.appState.serverUrl,
                  avatarUrl: avatar,
                  nickname: name,
                  size: 62,
                  highlight: true,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const XCardEyebrow('PLAYER CARD · 玩家名片'),
                      const SizedBox(height: 4),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (title.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        XCardBadge(title, tone: XBadgeTone.gold, compact: true),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (p != null) ...[
              if (p.bio.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: XCardColors.ice,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    p.bio,
                    style: const TextStyle(
                      fontSize: 13,
                      color: XCardColors.secondary,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Row(
                children: [
                  _MiniStat(label: '对局场次', value: '${p.gamesPlayed}'),
                  const SizedBox(width: 8),
                  _MiniStat(label: '获胜场次', value: '${p.gamesWon}'),
                  const SizedBox(width: 8),
                  _MiniStat(
                    label: '胜率',
                    value: '${p.winRate.round()}%',
                  ),
                  const SizedBox(width: 8),
                  _MiniStat(label: '发布规则', value: '${p.rulesPublished}'),
                ],
              ),
              if (p.recentMatches.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  '近期战绩',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 8),
                ...p.recentMatches.take(3).map(
                  (m) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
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
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${m.ruleName} · ${m.roomCode}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                        Text(
                          m.role == 'landlord'
                              ? '地主'
                              : m.role == 'peasant'
                              ? '农民'
                              : '玩家',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: XCardColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ] else if (_error != null) ...[
              Text(
                '无法获取详细战绩：$_error',
                style: const TextStyle(fontSize: 12, color: XCardColors.muted),
              ),
            ] else ...[
              const Text(
                '该玩家未绑定公开牌桌档案。',
                style: TextStyle(fontSize: 12.5, color: XCardColors.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  const _MiniStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: XCardColors.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: XCardColors.line),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 16,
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
