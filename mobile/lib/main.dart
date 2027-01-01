import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'screens/card_studio_screen.dart';
import 'screens/community_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/rule_editor_screen.dart';
import 'screens/table_screen.dart';
import 'services/app_state.dart';
import 'theme/xcard_theme.dart';
import 'widgets/player_avatar.dart';
import 'widgets/server_bar.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const XCardApp());
}

class XCardApp extends StatefulWidget {
  final XCardAppState? appState;
  final bool autoConnect;

  const XCardApp({
    super.key,
    this.appState,
    this.autoConnect = true,
  });

  @override
  State<XCardApp> createState() => _XCardAppState();
}

class _XCardAppState extends State<XCardApp> {
  late final XCardAppState _appState;
  late final bool _ownsState;
  final _ruleDraftNotifier = ValueNotifier<Map<String, dynamic>?>(null);
  final _scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<String>? _toastSub;

  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _ownsState = widget.appState == null;
    _appState = widget.appState ?? XCardAppState();
    _appState.addListener(_onStateChanged);
    _toastSub = _appState.toastMessage.listen(_showToast);
    _boot();
  }

  Future<void> _boot() async {
    await _appState.initialize();
    if (!mounted) return;
    if (widget.autoConnect) {
      await _autoDiscoverLan();
    }
  }

  Future<bool?> _autoDiscoverLan() => _appState.autoConnectLan();

  Future<void> _connectTo(String url) => _appState.connectToServer(url);

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  void _showToast(String message) {
    final messenger = _scaffoldMessengerKey.currentState;
    if (messenger == null || message.trim().isEmpty) return;
    final inMatch =
        _tabIndex == 0 &&
        _appState.roomState != null &&
        _appState.roomState!.phase != 'lobby';
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        margin: EdgeInsets.fromLTRB(14, 0, 14, inMatch ? 64 : 16),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _forkToEditor(Map<String, dynamic> ruleJson) {
    final copy = Map<String, dynamic>.from(ruleJson);
    copy['id'] = null;
    final timing = copy['timing'];
    if (timing is Map) {
      copy['timing'] = {...timing, 'locked': false};
    }
    _ruleDraftNotifier.value = copy;
    setState(() => _tabIndex = 2);
  }

  void _jumpToTable() {
    setState(() => _tabIndex = 0);
  }

  @override
  void dispose() {
    _toastSub?.cancel();
    _appState.removeListener(_onStateChanged);
    _ruleDraftNotifier.dispose();
    if (_ownsState) _appState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = _appState.roomState;
    final inLiveMatch =
        _tabIndex == 0 && room != null && room.phase != 'lobby';
    final connecting = _appState.connectingServer || _appState.discoveringLan;
    final online = _appState.serverInfo != null && _appState.serverError == null;

    return MaterialApp(
      title: 'X-Card',
      debugShowCheckedModeBanner: false,
      theme: buildXCardTheme(),
      scaffoldMessengerKey: _scaffoldMessengerKey,
      home: Builder(
        builder: (homeContext) => XCardBackdrop(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: inLiveMatch
                ? null
                : PreferredSize(
                    preferredSize: const Size.fromHeight(56),
                    child: Container(
                      decoration: const BoxDecoration(
                        color: Color(0xEBFFFFFF),
                        border: Border(
                          bottom: BorderSide(color: XCardColors.line),
                        ),
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            children: [
                              // Brand Mark
                              Transform.rotate(
                                angle: -0.14,
                                child: Container(
                                  width: 28,
                                  height: 33,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: XCardColors.ice,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: const Color(0xFFCFDAFD),
                                    ),
                                  ),
                                  child: const Text(
                                    '♠',
                                    style: TextStyle(
                                      fontSize: 18,
                                      color: XCardColors.accent,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                'X-CARD',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.3,
                                  color: XCardColors.text,
                                ),
                              ),
                              const SizedBox(width: 8),
                              // Active room pill when browsing other tabs
                              if (room != null && _tabIndex != 0) ...[
                                Flexible(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: InkWell(
                                      onTap: _jumpToTable,
                                      borderRadius: BorderRadius.circular(20),
                                      child: XCardBadge(
                                        '#${room.roomCode}',
                                        tone: XBadgeTone.accent,
                                        icon: Icons.meeting_room_rounded,
                                        compact: true,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                              ] else
                                const Spacer(),
                              // Subtle LAN status pill (tap for LAN discovery / advanced settings)
                              InkWell(
                                onTap: () => showLanConnectionSheet(
                                  homeContext,
                                  _appState,
                                  onAutoDiscover: _autoDiscoverLan,
                                  onManualConnect: _connectTo,
                                ),
                                borderRadius: BorderRadius.circular(20),
                                child: XCardBadge(
                                  connecting
                                      ? '搜寻中'
                                      : online
                                      ? '局域网'
                                      : '未连接',
                                  tone: connecting
                                      ? XBadgeTone.gold
                                      : online
                                      ? XBadgeTone.success
                                      : XBadgeTone.danger,
                                  icon: connecting
                                      ? Icons.radar_rounded
                                      : online
                                      ? Icons.wifi_rounded
                                      : Icons.wifi_off_rounded,
                                  compact: true,
                                ),
                              ),
                              const SizedBox(width: 6),
                              // Clickable Profile Avatar Pill (compact when room pill shown)
                              InkWell(
                                onTap: () => setState(() => _tabIndex = 4),
                                borderRadius: BorderRadius.circular(22),
                                child: Container(
                                  padding: EdgeInsets.fromLTRB(
                                    3,
                                    3,
                                    room != null && _tabIndex != 0 ? 3 : 8,
                                    3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: XCardColors.ice,
                                    borderRadius: BorderRadius.circular(22),
                                    border: Border.all(
                                      color: XCardColors.lineStrong,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PlayerAvatarWidget(
                                        baseUrl: _appState.serverUrl,
                                        avatarUrl:
                                            _appState.profile?.avatarUrl,
                                        nickname: _appState.nickname.isEmpty
                                            ? '玩家'
                                            : _appState.nickname,
                                        size: 26,
                                      ),
                                      if (room == null || _tabIndex == 0) ...[
                                        const SizedBox(width: 5),
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 68,
                                          ),
                                          child: Text(
                                            _appState.nickname.isEmpty
                                                ? '我的主页'
                                                : _appState.nickname,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: XCardColors.text,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
            body: SafeArea(
              top: inLiveMatch,
              bottom: false,
              child: IndexedStack(
                index: _tabIndex,
                children: [
                  TableScreen(
                    appState: _appState,
                    connectingServer: connecting,
                    serverError: _appState.serverError,
                    onAutoDiscoverLan: _autoDiscoverLan,
                    onOpenServerSwitcher: () => showLanConnectionSheet(
                      homeContext,
                      _appState,
                      onAutoDiscover: _autoDiscoverLan,
                      onManualConnect: _connectTo,
                    ),
                  ),
                  CardStudioScreen(appState: _appState),
                  RuleEditorScreen(
                    appState: _appState,
                    draftNotifier: _ruleDraftNotifier,
                    onCreatedRoom: _jumpToTable,
                  ),
                  CommunityScreen(
                    appState: _appState,
                    onForkToEditor: _forkToEditor,
                    onCreatedRoom: _jumpToTable,
                  ),
                  ProfileScreen(appState: _appState),
                ],
              ),
            ),
            bottomNavigationBar: inLiveMatch
                ? null
                : Container(
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(color: XCardColors.line),
                      ),
                    ),
                    child: NavigationBar(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (idx) =>
                          setState(() => _tabIndex = idx),
                      destinations: const [
                        NavigationDestination(
                          icon: Icon(Icons.style_outlined),
                          selectedIcon: Icon(Icons.style_rounded),
                          label: '联机牌桌',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.palette_outlined),
                          selectedIcon: Icon(Icons.palette_rounded),
                          label: '卡面工坊',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.tune_outlined),
                          selectedIcon: Icon(Icons.tune_rounded),
                          label: '规则工坊',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.explore_outlined),
                          selectedIcon: Icon(Icons.explore_rounded),
                          label: '规则社区',
                        ),
                        NavigationDestination(
                          icon: Icon(Icons.person_outline_rounded),
                          selectedIcon: Icon(Icons.person_rounded),
                          label: '个人主页',
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
