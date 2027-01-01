import 'package:material_ui/material_ui.dart';

import '../services/app_state.dart';
import '../services/lan_discovery.dart';
import '../theme/xcard_theme.dart';

/// Opens the LAN Host Discovery & Advanced Manual IP modal sheet.
/// Kept hidden behind the subtle AppBar status pill so casual players never
/// need to think about IP addresses or ports.
Future<void> showLanConnectionSheet(
  BuildContext context,
  XCardAppState appState, {
  required Future<bool?> Function() onAutoDiscover,
  required Future<void> Function(String url) onManualConnect,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _LanConnectionSheet(
      appState: appState,
      onAutoDiscover: onAutoDiscover,
      onManualConnect: onManualConnect,
    ),
  );
}

class _LanConnectionSheet extends StatefulWidget {
  final XCardAppState appState;
  final Future<bool?> Function() onAutoDiscover;
  final Future<void> Function(String url) onManualConnect;

  const _LanConnectionSheet({
    required this.appState,
    required this.onAutoDiscover,
    required this.onManualConnect,
  });

  @override
  State<_LanConnectionSheet> createState() => _LanConnectionSheetState();
}

class _LanConnectionSheetState extends State<_LanConnectionSheet> {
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

  bool get _isBusy =>
      _testing ||
      widget.appState.discoveringLan ||
      widget.appState.connectingServer;

  Future<void> _scanLan() async {
    if (_isBusy) return;
    setState(() {
      _testing = true;
      _statusMessage = null;
      _isError = false;
    });
    final ok = await widget.onAutoDiscover();
    if (!mounted) return;
    _controller.text = widget.appState.serverUrl;
    setState(() {
      _testing = false;
      if (ok == true) {
        _statusMessage = '已自动连接局域网主机：${widget.appState.serverUrl}';
        _isError = false;
      } else if (ok == false) {
        _statusMessage =
            widget.appState.lanDiscoveryError ??
            '当前 Wi-Fi 下未发现运行中的 X-Card 主机';
        _isError = true;
      }
    });
  }

  Future<void> _connectManual(String url) async {
    if (_isBusy) return;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    if (!isLanOrLocalUrl(trimmed)) {
      setState(() {
        _statusMessage = '仅支持局域网联机，请输入同一 Wi-Fi 下的局域网地址（如 http://192.168.1.x:8000）';
        _isError = true;
      });
      return;
    }
    _controller.text = trimmed;
    setState(() {
      _testing = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      await widget.onManualConnect(trimmed);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusMessage = '已连接：$trimmed';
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

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final app = widget.appState;
        final online = app.serverInfo != null;
        final inRoom = app.roomState != null;
        final discovered = app.discoveredServers;
        final scanning = _isBusy;

        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SafeArea(
            child: Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.82,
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
                              XCardEyebrow('LAN AUTO-CONNECT'),
                              SizedBox(height: 4),
                              Text(
                                '局域网联机状态',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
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
                    const SizedBox(height: 4),
                    const Text(
                      '手机与电脑连入同一 Wi-Fi 后，打开 App 即可自动发现电脑主机，直接输入房间号进房，无需手填 IP。',
                      style: TextStyle(
                        fontSize: 12,
                        color: XCardColors.secondary,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Current status box
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: online ? XCardColors.foam : XCardColors.cream,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: online
                              ? XCardColors.mintBorder
                              : XCardColors.goldBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            online
                                ? Icons.wifi_rounded
                                : Icons.wifi_find_rounded,
                            size: 18,
                            color: online
                                ? XCardColors.valid
                                : XCardColors.amber,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  online ? '已连接局域网主机' : '尚未连接局域网主机',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: online
                                        ? XCardColors.valid
                                        : XCardColors.amber,
                                  ),
                                ),
                                if (online)
                                  Text(
                                    app.serverUrl,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: XCardColors.secondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (inRoom) ...[
                      const SizedBox(height: 10),
                      const Text(
                        '当前已在房间中，切换其他局域网主机前请先离开房间。',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: XCardColors.amber,
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    XPrimaryButton(
                      label: scanning ? '正在自动搜索同 Wi-Fi 主机…' : '自动搜索局域网主机',
                      icon: Icons.radar_rounded,
                      loading: scanning,
                      expand: true,
                      onPressed: scanning ? null : _scanLan,
                    ),

                    if (_statusMessage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _isError
                              ? XCardColors.blush
                              : XCardColors.foam,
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

                    if (discovered.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Text(
                        '发现的局域网主机',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: XCardColors.secondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final srv in discovered)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: srv.baseUrl == app.serverUrl
                                ? XCardColors.ice
                                : XCardColors.bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: srv.baseUrl == app.serverUrl
                                  ? XCardColors.sky
                                  : XCardColors.line,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      srv.serverName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '${srv.baseUrl} · ${srv.roomCount} 个房间',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: XCardColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (srv.baseUrl == app.serverUrl && online)
                                const XCardBadge(
                                  '当前',
                                  tone: XBadgeTone.success,
                                  compact: true,
                                )
                              else
                                OutlinedButton(
                                  onPressed: scanning || inRoom
                                      ? null
                                      : () => _connectManual(srv.baseUrl),
                                  child: const Text('连接'),
                                ),
                            ],
                          ),
                        ),
                    ],

                    const SizedBox(height: 8),
                    // Advanced collapsible manual LAN IP fallback
                    Theme(
                      data: Theme.of(context).copyWith(
                        dividerColor: Colors.transparent,
                      ),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text(
                          '高级：手动填写局域网 IP（备用）',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: XCardColors.secondary,
                          ),
                        ),
                        children: [
                          TextField(
                            controller: _controller,
                            enabled: !scanning,
                            keyboardType: TextInputType.url,
                            textInputAction: TextInputAction.go,
                            onSubmitted: scanning ? null : _connectManual,
                            decoration: const InputDecoration(
                              labelText: '局域网地址',
                              hintText: '例如 http://192.168.1.104:8000',
                              prefixIcon: Icon(Icons.lan_rounded, size: 18),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: scanning
                                  ? null
                                  : () => _connectManual(_controller.text),
                              child: const Text('连接指定局域网地址'),
                            ),
                          ),
                        ],
                      ),
                    ),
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
