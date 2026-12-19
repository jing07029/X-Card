import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../theme/xcard_theme.dart';

/// Compact server status bar on the Entry screen & accessible from header.
class ServerConnectionBar extends StatelessWidget {
  final XCardAppState appState;
  final bool connecting;
  final String? lastError;
  final VoidCallback onOpenSwitcher;

  const ServerConnectionBar({
    super.key,
    required this.appState,
    required this.connecting,
    this.lastError,
    required this.onOpenSwitcher,
  });

  @override
  Widget build(BuildContext context) {
    final info = appState.serverInfo;
    final online = info != null && lastError == null;
    final statusColor = connecting
        ? XCardColors.gold
        : online
        ? XCardColors.mint
        : XCardColors.coral;

    return InkWell(
      onTap: onOpenSwitcher,
      borderRadius: BorderRadius.circular(14),
      child: XCardPanel(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        borderRadius: 14,
        borderColor: online ? XCardColors.line : XCardColors.dangerBorder,
        child: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: statusColor.withValues(alpha: 0.45),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          appState.serverUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: XCardColors.text,
                          ),
                        ),
                      ),
                      if (info?.publicUrl != null) ...[
                        const SizedBox(width: 6),
                        const XCardBadge(
                          '公网隧道',
                          tone: XBadgeTone.success,
                          compact: true,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    connecting
                        ? '正在连接服务器...'
                        : online
                        ? (info.lanUrls.isNotEmpty
                              ? '已连接 · 局域网 ${info.lanUrls.first}'
                              : '已连接 · 可自由联机')
                        : (lastError ?? '未连接，点此切换本机/局域网/公网地址'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: online ? XCardColors.muted : XCardColors.danger,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const XCardBadge('切换服务器', tone: XBadgeTone.accent, compact: true),
          ],
        ),
      ),
    );
  }
}

/// Modal bottom sheet for switching server origin, testing `/api/v1/health`,
/// and inspecting `public_url` / `lan_urls` / `virtual_nics_filtered`.
Future<void> showServerSwitcherSheet(
  BuildContext context,
  XCardAppState appState, {
  Future<void> Function(String url)? onConnect,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ServerSwitcherSheet(
      appState: appState,
      onConnect: onConnect,
    ),
  );
}

class _ServerSwitcherSheet extends StatefulWidget {
  final XCardAppState appState;
  final Future<void> Function(String url)? onConnect;

  const _ServerSwitcherSheet({
    required this.appState,
    this.onConnect,
  });

  @override
  State<_ServerSwitcherSheet> createState() => _ServerSwitcherSheetState();
}

class _ServerSwitcherSheetState extends State<_ServerSwitcherSheet> {
  late final TextEditingController _controller;
  bool _testing = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.appState.serverUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _connect(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _controller.text = trimmed;
    setState(() {
      _testing = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      if (widget.onConnect != null) {
        await widget.onConnect!(trimmed);
      } else {
        await widget.appState.connectToServer(trimmed);
      }
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusMessage = '连接成功：$trimmed';
        _isError = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusMessage = e.toString();
        _isError = true;
      });
    }
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制$label：$text'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final info = widget.appState.serverInfo;
        final inRoom = widget.appState.roomState != null;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SafeArea(
            child: Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.85,
              ),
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
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: XCardColors.lineStrong,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              XCardEyebrow('SERVER GATEWAY'),
                              SizedBox(height: 4),
                              Text(
                                '联机服务器设置',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: XCardColors.text,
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
                    const SizedBox(height: 6),
                    const Text(
                      'USB 调试默认使用 http://127.0.0.1:8000（配合 adb reverse），同一 Wi-Fi 可直连电脑局域网 IP，公网联机请粘贴 --tunnel auto 生成的 https 地址。',
                      style: TextStyle(fontSize: 12, color: XCardColors.secondary),
                    ),
                    if (inRoom) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: XCardColors.cream,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: XCardColors.goldBorder),
                        ),
                        child: const Text(
                          '当前已在房间中，切换不同服务器前请先离开房间。',
                          style: TextStyle(fontSize: 12, color: XCardColors.amber),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    TextField(
                      controller: _controller,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      onSubmitted: _connect,
                      decoration: const InputDecoration(
                        labelText: '服务器地址',
                        hintText:
                            'http://127.0.0.1:8000 或 https://xxx.trycloudflare.com',
                        prefixIcon: Icon(Icons.dns_rounded, size: 19),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: XPrimaryButton(
                            label: _testing ? '正在检测连接...' : '检测并连接',
                            icon: Icons.bolt_rounded,
                            loading: _testing,
                            expand: true,
                            onPressed: () => _connect(_controller.text),
                          ),
                        ),
                      ],
                    ),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _isError ? XCardColors.blush : XCardColors.foam,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _isError
                                ? XCardColors.dangerBorder
                                : XCardColors.mintBorder,
                          ),
                        ),
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _isError
                                ? XCardColors.danger
                                : XCardColors.valid,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Text(
                      '快捷 / 历史地址',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: XCardColors.secondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: widget.appState.recentServerUrls.map((url) {
                        final active = url == widget.appState.serverUrl;
                        return ActionChip(
                          avatar: Icon(
                            active
                                ? Icons.check_circle_rounded
                                : Icons.history_rounded,
                            size: 16,
                            color:
                                active ? XCardColors.accent : XCardColors.muted,
                          ),
                          label: Text(
                            url,
                            style: TextStyle(
                              fontSize: 12,
                              color:
                                  active ? XCardColors.accent : XCardColors.text,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          backgroundColor:
                              active ? XCardColors.ice : Colors.white,
                          side: BorderSide(
                            color: active
                                ? XCardColors.sky
                                : XCardColors.lineStrong,
                          ),
                          onPressed: _testing ? null : () => _connect(url),
                        );
                      }).toList(),
                    ),
                    if (info != null) ...[
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 12),
                      const Text(
                        '当前服务器网络信息',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: XCardColors.secondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (info.publicUrl != null)
                        _NetworkUrlTile(
                          badge: '公网隧道',
                          tone: XBadgeTone.success,
                          url: info.publicUrl!,
                          onCopy: () => _copy(info.publicUrl!, '公网地址'),
                        ),
                      for (final lan in info.lanUrls)
                        _NetworkUrlTile(
                          badge: '局域网',
                          tone: XBadgeTone.accent,
                          url: lan,
                          onCopy: () => _copy(lan, '局域网地址'),
                        ),
                      for (final mesh in info.vpnMeshUrls)
                        _NetworkUrlTile(
                          badge: '组网 VPN',
                          tone: XBadgeTone.gold,
                          url: mesh,
                          onCopy: () => _copy(mesh, 'VPN 组网地址'),
                        ),
                      if (info.virtualNicsFiltered.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '已自动过滤虚拟代理网卡：${info.virtualNicsFiltered.join(', ')}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: XCardColors.muted,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NetworkUrlTile extends StatelessWidget {
  final String badge;
  final XBadgeTone tone;
  final String url;
  final VoidCallback onCopy;

  const _NetworkUrlTile({
    required this.badge,
    required this.tone,
    required this.url,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          XCardBadge(badge, tone: tone, compact: true),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: XCardColors.text),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '复制',
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 16),
          ),
        ],
      ),
    );
  }
}
