import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/pattern_matcher.dart';
import '../models/card_model.dart';
import '../models/profile_model.dart';
import '../models/room_model.dart';
import '../models/rule_model.dart';
import 'api_client.dart';
import 'lan_discovery.dart';
import 'room_socket.dart';

abstract interface class PreferencesStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class SharedPreferencesStore implements PreferencesStore {
  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String key, String? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }
}

const _defaults = ['http://127.0.0.1:8000', 'http://10.3.47.237:8000'];

class XCardAppState extends ChangeNotifier {
  final PreferencesStore preferences;
  final http.Client _client;
  final bool _ownsClient;
  final SocketConnector? connector;
  final LanDiscoverer? lanDiscoverer;
  XCardAppState({
    PreferencesStore? preferences,
    http.Client? client,
    this.connector,
    this.lanDiscoverer,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       preferences = preferences ?? SharedPreferencesStore();
  XCardApiClient? _activeApi;
  XCardApiClient get _api =>
      _activeApi ??= XCardApiClient(serverUrl, client: _client);
  XCardApiClient get api => _api;
  String serverUrl = _defaults.first;
  List<String> recentServerUrls = _defaults;
  ServerInfo? serverInfo;
  List<DiscoveredLanServer> discoveredServers = [];
  bool discoveringLan = false;
  bool connectingServer = false;
  String? serverError;
  String? lanDiscoveryError;
  List<CardFacePack> packs = [];
  List<CommunityRuleEntry> rules = [];
  List<RoomSummary> openRooms = [];
  ProfileAuth? profileAuth;
  PlayerProfile? profile;
  String? profileAuthError;
  String nickname = '', packId = 'base';
  int _serverGen = 0, _revision = 0, _connectSeq = 0, _rulesSeq = 0;
  int _profileIdentityGen = 0, _profileMutationSeq = 0, _profileReadSeq = 0;
  int get profileSeq => _profileMutationSeq;

  void _checkServer(int gen) {
    if (_disposed || gen != _serverGen) throw StateError('Server changed');
  }

  bool _disposed = false, _busyRoom = false;
  Future<PlayerProfile>? _pendingProfile;
  RoomState? roomState;
  SavedSession? session, savedSession;
  RoomSocketConnection? _socket;
  String connection = 'disconnected';
  final selectedCardIds = <String>{};
  String smartNotice = '';
  double clockOffset = 0;
  final _chat = <String, ChatMessage>{};
  List<ChatMessage> get chatMessages => _chat.values.toList(growable: false);
  final actionEvents = <Json>[];
  final _toasts = StreamController<String>.broadcast();
  Stream<String> get toastMessage => _toasts.stream;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _toast(String value) {
    if (!_disposed) _toasts.add(value);
  }

  // Retain even removals in memory if the platform store becomes unavailable.
  final _memory = <String, String?>{};
  Future<void> _writes = Future.value();
  void _save(String key, Object? value) {
    final encoded = value == null ? null : jsonEncode(value);
    _memory[key] = encoded;
    _writes = _writes
        .then((_) => preferences.write(key, encoded))
        .catchError((Object _) {});
  }

  Future<dynamic> _read(String key) async {
    try {
      final raw = _memory.containsKey(key)
          ? _memory[key]
          : await preferences.read(key);
      return raw == null ? null : jsonDecode(raw);
    } on Object {
      return null;
    }
  }

  String get _key => 'xcard.$serverUrl';
  void _persist() {
    _save(_key, {
      'auth': profileAuth?.toJson(),
      'session': savedSession?.toJson(),
      'nickname': nickname,
      'pack': packId,
    });
  }

  Future<void>? _initializing;
  Future<void> initialize() => _initializing ??= _restore();
  Future<void> _restore() async {
    final recent = await _read('xcard.servers');
    if (recent is List) {
      final urls = <String>{};
      for (final url in recent.whereType<String>()) {
        try {
          final normalized = normalizeBaseUrl(url);
          if (isLanOrLocalUrl(normalized)) {
            urls.add(normalized);
          }
        } on FormatException {
          continue;
        }
      }
      if (urls.isNotEmpty) {
        recentServerUrls = urls.toList();
        serverUrl = urls.first;
      } else {
        recentServerUrls = _defaults;
        serverUrl = _defaults.first;
      }
    }
    final identity = await _read(_key);
    if (_disposed) return;
    _restoreIdentity(identity);
    _notify();
  }

  void _restoreIdentity(dynamic data) {
    profileAuth = null;
    savedSession = null;
    profile = null;
    profileAuthError = null;
    nickname = '';
    packId = 'base';
    if (data is! Json) return;
    if (data['nickname'] is String) nickname = data['nickname'];
    if (data['pack'] is String) packId = data['pack'];
    try {
      if (data['auth'] is Json) {
        final a = ProfileAuth.fromJson(data['auth']);
        if (a.profileId.isNotEmpty && a.profileToken.isNotEmpty) {
          profileAuth = a;
        }
      }
    } on TypeError {
      /* Ignore corrupt identity. */
    }
    try {
      if (data['session'] is Json) {
        final s = SavedSession.fromJson(data['session']);
        if ([
          s.roomCode,
          s.playerId,
          s.playerToken,
          s.nickname,
        ].every((v) => v.isNotEmpty)) {
          savedSession = s;
        }
      }
    } on TypeError {
      /* Ignore corrupt session. */
    }
  }

  /// Automatically discovers X-Card servers on the same Wi-Fi LAN and connects.
  /// Shares `_connectSeq` with manual `connectToServer` so newer operations
  /// always supersede older scans cleanly.
  /// Returns `true` if connected, `false` if no LAN host found, or `null` if
  /// cancelled/superseded by a newer connection attempt.
  Future<bool?> autoConnectLan({String? targetRoomCode}) async {
    await initialize();
    if (_disposed) return null;
    final seq = ++_connectSeq;
    discoveringLan = true;
    connectingServer = true;
    lanDiscoveryError = null;
    serverError = null;
    _notify();
    try {
      final discover = lanDiscoverer ??
          ({
            List<String> knownUrls = const [],
            int httpPort = kDefaultHttpPort,
            int discoveryPort = kLanDiscoveryPort,
          }) => LanDiscoveryService.discover(
            knownUrls: knownUrls,
            httpPort: httpPort,
            discoveryPort: discoveryPort,
          );
      final found = await discover(knownUrls: recentServerUrls);
      if (_disposed || seq != _connectSeq) return null;
      discoveredServers = found;
      if (found.isEmpty) {
        lanDiscoveryError = '未发现同一 Wi-Fi 下的电脑主机，请先在电脑运行 X-Card';
        serverError = lanDiscoveryError;
        discoveringLan = false;
        connectingServer = false;
        _notify();
        return false;
      }

      DiscoveredLanServer chosen = found.first;
      final normalizedCode = targetRoomCode?.trim().toUpperCase();
      if (normalizedCode != null && normalizedCode.isNotEmpty) {
        final match = found
            .where((s) => s.rooms.contains(normalizedCode))
            .firstOrNull;
        if (match != null) chosen = match;
      }

      // If currently seated in a room on another server, do not force-switch.
      if (roomState != null && chosen.baseUrl != serverUrl) {
        discoveringLan = false;
        connectingServer = false;
        _notify();
        return true;
      }

      final connected = await _connectInternal(chosen.baseUrl, seq);
      if (_disposed || seq != _connectSeq) return null;
      if (!connected) return null;
      lanDiscoveryError = null;
      serverError = null;
      discoveringLan = false;
      connectingServer = false;
      _notify();
      return true;
    } on Object catch (e) {
      if (!_disposed && seq == _connectSeq) {
        lanDiscoveryError = e.toString();
        serverError = lanDiscoveryError;
        discoveringLan = false;
        connectingServer = false;
        _notify();
        return false;
      }
      return null;
    }
  }

  /// Mobile-game one-tap entry: validates room code, auto-discovers the LAN
  /// host if not yet connected (or if the cached host went offline / doesn't
  /// have that room), and joins the room seamlessly without asking for any IP.
  Future<void> quickJoinByCode(String rawCode) async {
    final code = rawCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{4,8}$').hasMatch(code)) {
      throw const FormatException('房间号需为 4–8 位字母或数字');
    }
    if (serverInfo == null) {
      final res = await autoConnectLan(targetRoomCode: code);
      if (res == null) return; // Superseded by a newer connect operation.
      if (!res) {
        throw const ApiException('未找到局域网主机，请确认电脑与手机在同一 Wi-Fi 且已启动 X-Card');
      }
    }
    final activeSeq = _connectSeq;
    final previousUrl = serverUrl;
    try {
      await joinRoom(code);
    } on ApiException catch (e) {
      if (e.code != 'room_not_found' ||
          roomState != null ||
          activeSeq != _connectSeq) {
        rethrow;
      }
      // Room might be hosted on another computer on the same LAN — re-scan once.
      final res = await autoConnectLan(targetRoomCode: code);
      if (res != true || serverUrl == previousUrl) rethrow;
      await joinRoom(code);
    } on Object {
      // Transport failure (cached LAN server went offline or changed IP):
      // invalidate stale state, rediscover once, verify room exists, then join.
      if (roomState != null || activeSeq != _connectSeq) rethrow;
      serverInfo = null;
      _notify();
      final res = await autoConnectLan(targetRoomCode: code);
      if (res != true) rethrow;
      await joinRoom(code);
    }
  }

  Future<void> connectToServer(String url) async {
    await initialize();
    final target = normalizeBaseUrl(url);
    if (!isLanOrLocalUrl(target)) {
      throw const FormatException(
        '仅支持局域网联机，请输入同一 Wi-Fi 下的局域网地址（如 http://192.168.1.x:8000）',
      );
    }
    if (roomState != null && target != serverUrl) {
      throw StateError('请先离开当前房间');
    }
    final seq = ++_connectSeq;
    discoveringLan = false;
    connectingServer = true;
    serverError = null;
    _notify();
    try {
      await _connectInternal(target, seq);
      if (!_disposed && seq == _connectSeq) {
        connectingServer = false;
        serverError = null;
        lanDiscoveryError = null;
        _notify();
      }
    } on Object catch (e) {
      if (!_disposed && seq == _connectSeq) {
        connectingServer = false;
        serverError = e.toString();
        _notify();
      }
      rethrow;
    }
  }

  Future<bool> _connectInternal(String target, int seq) async {
    final next = XCardApiClient(target, client: _client);
    try {
      if ((await next.health())['status'] != 'ok') {
        throw const ApiException('服务器不可用');
      }
    } on Object {
      next.close();
      rethrow;
    }
    if (seq != _connectSeq || _disposed) {
      next.close();
      return false;
    }
    if (target != serverUrl) {
      // Switch the API and its credentials together, after the last await.
      final identity = await _read('xcard.$target');
      if (seq != _connectSeq || _disposed) {
        next.close();
        return false;
      }
      if (roomState != null) {
        next.close();
        throw StateError('请先离开当前房间');
      }
      _serverGen++;
      _profileIdentityGen++;
      _pendingProfile = null;
      _revision++;
      _activeApi = next;
      serverUrl = target;
      serverInfo = null;
      packs = [];
      rules = [];
      openRooms = [];
      _restoreIdentity(identity);
    } else {
      next.close();
    }
    recentServerUrls = {target, ...recentServerUrls}.toList();
    _save('xcard.servers', recentServerUrls);
    final current = _api;
    await Future.wait<void>([
      _flushDepartures(current),
      current.serverInfo().then((v) {
        if (seq == _connectSeq) serverInfo = v;
      }),
      current.listPacks().then((v) {
        if (seq == _connectSeq) packs = v;
      }),
      current.listRooms().then((v) {
        if (seq == _connectSeq) openRooms = v;
      }),
      refreshRules(),
      ensureProfile().then<void>((_) {}),
    ]).whenComplete(_notify);
    return !_disposed && seq == _connectSeq;
  }

  Future<void> refreshRules() async {
    final source = _api;
    final gen = _serverGen, seq = ++_rulesSeq;
    bool stale() => _disposed || gen != _serverGen || seq != _rulesSeq;
    final pages = await Future.wait([
      source.listCommunityRules(),
      source.listCommunityRules(officialOnly: true, limit: 100),
    ]);
    final presets = [...pages.last.items];
    while (presets.length < pages.last.total) {
      if (stale()) return;
      final page = await source.listCommunityRules(
        officialOnly: true,
        limit: 100,
        offset: presets.length,
      );
      if (page.items.isEmpty) break;
      presets.addAll(page.items);
    }
    if (stale()) return;
    rules = {
      for (final item in [...presets, ...pages.first.items]) item.id: item,
    }.values.toList();
    _notify();
  }

  Future<void> refreshRooms() async {
    final source = _api;
    final gen = _serverGen;
    try {
      final list = await source.listRooms();
      if (_disposed || gen != _serverGen) return;
      openRooms = list;
      _notify();
    } on ApiException {
      rethrow;
    } on Object {
      // Cached server became unreachable; clear stale serverInfo and rediscover.
      if (_disposed || gen != _serverGen || roomState != null) rethrow;
      serverInfo = null;
      _notify();
      final res = await autoConnectLan();
      if (res == false) rethrow;
    }
  }

  Future<void> refreshPacks() async {
    final source = _api;
    final gen = _serverGen;
    final list = await source.listPacks();
    if (_disposed || gen != _serverGen) return;
    packs = list;
    _notify();
  }

  void clearSavedSession() {
    savedSession = null;
    _persist();
    _notify();
  }

  void setNickname(String value) {
    nickname = value.trim();
    _persist();
    _notify();
  }

  void _apply(PlayerProfile value, {bool sync = false}) {
    if (sync || nickname.isEmpty || nickname == profile?.nickname) {
      nickname = value.nickname;
    }
    if (sync && session != null) {
      savedSession = session = SavedSession.fromJson({
        ...session!.toJson(),
        'nickname': nickname,
      });
    }
    profile = value;
    _persist();
    _notify();
  }

  Future<T> _authorized<T>(Future<T> Function(ProfileAuth) operation) async {
    final auth = profileAuth!;
    try {
      return await operation(auth);
    } on ApiException catch (e) {
      if (auth == profileAuth && (e.status == 401 || e.status == 403)) {
        profileAuthError = '本机牌桌档案认证失效，请重置并重建身份。当前房间凭证仍保留。';
        _toast(profileAuthError!);
        _notify();
      }
      rethrow;
    }
  }

  Future<PlayerProfile> loadProfile() async {
    if (profileAuth == null) return ensureProfile();
    final startGen = _serverGen, startApi = _api;
    final seq = ++_profileReadSeq, mutation = _profileMutationSeq;
    final result = await _authorized((a) => startApi.getProfile(a.profileId));
    _checkServer(startGen);
    if (seq == _profileReadSeq && mutation == _profileMutationSeq) {
      _apply(result);
    }
    return profile ?? result;
  }

  Future<PlayerProfile> ensureProfile() {
    final startGen = _serverGen, startApi = _api;
    return _pendingProfile ??= _ensure(startGen, startApi).whenComplete(() {
      if (startGen == _serverGen) _pendingProfile = null;
    });
  }

  Future<PlayerProfile> _ensure(int gen, XCardApiClient source) async {
    final auth = profileAuth;
    final identity = _profileIdentityGen;
    if (auth != null) {
      try {
        final result = await loadProfile();
        _checkServer(gen);
        return result;
      } on ApiException catch (e) {
        _checkServer(gen);
        if (e.status != 404 || identity != _profileIdentityGen ||
            auth != profileAuth) {
          rethrow;
        }
      }
    }
    return _createProfile(gen, source, identity);
  }

  Future<PlayerProfile> resetProfile() =>
      _createProfile(_serverGen, _api, ++_profileIdentityGen);

  Future<PlayerProfile> _createProfile(
    int gen, XCardApiClient source, int identity,
  ) async {
    final data = await source.createProfile({
      'nickname': nickname.isEmpty ? '玩家' : nickname,
      'favorite_pack_id': packId,
    });
    _checkServer(gen);
    final created = PlayerProfile.fromJson(data['profile']);
    if (identity == _profileIdentityGen) {
      _profileMutationSeq++;
      profileAuth = ProfileAuth(
        profileId: created.id,
        profileToken: data['profile_token'],
      );
      profileAuthError = null;
      _apply(created);
    }
    return profile ?? created;
  }

  Future<PlayerProfile> _mutate(
    Future<PlayerProfile> Function(XCardApiClient, ProfileAuth) action, {
    bool sync = false,
  }) async {
    final startGen = _serverGen, startApi = _api;
    if (profileAuth == null) await ensureProfile();
    _checkServer(startGen);
    final auth = profileAuth;
    final result = await _authorized((a) => action(startApi, a));
    _checkServer(startGen);
    if (auth == profileAuth && !_disposed) {
      _profileMutationSeq++;
      _apply(result, sync: sync);
    }
    return result;
  }

  Future<PlayerProfile> updateProfile(Json data) => _mutate(
    (api, a) => api.updateProfile(a.profileId, a.profileToken, data),
    sync: data.containsKey('nickname'),
  );
  Future<PlayerProfile> uploadAvatar(List<int> bytes, String filename) =>
      _mutate(
        (api, a) => api.uploadAvatar(a.profileId, a.profileToken, bytes, filename),
      );
  Future<PlayerProfile> deleteAvatar() =>
      _mutate((api, a) => api.deleteAvatar(a.profileId, a.profileToken));

  Future<void> _refreshProfile() async {
    try {
      await loadProfile();
    } on Object {
      /* The preceding operation already succeeded. */
    }
  }

  Future<CommunityRuleEntry> publishRule(Json data) async {
    final startGen = _serverGen, startApi = _api;
    if (profile == null) await ensureProfile();
    _checkServer(startGen);
    final result = await _authorized(
      (a) => startApi.publishRule({
        ...data,
        'author_profile_id': a.profileId,
      }, a.profileToken),
    );
    _checkServer(startGen);
    await _refreshProfile();
    _checkServer(startGen);
    return result;
  }

  Future<void> createRoom([Json options = const {}]) =>
      _enter(options: options);
  Future<void> joinRoom(String code) {
    code = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{4,8}$').hasMatch(code)) {
      throw const FormatException('房间号需为 4–8 位字母或数字');
    }
    if (roomState?.roomCode == code && connection != 'disconnected') {
      return Future.value();
    }
    return _enter(
      code: code,
      resume: savedSession?.roomCode == code ? savedSession : null,
    );
  }

  Future<void> resumeSavedSession() async {
    final saved = savedSession;
    if (saved != null) await _enter(code: saved.roomCode, resume: saved);
  }

  Future<Json> _rejoin(XCardApiClient api, SavedSession saved) =>
      api.joinRoom(saved.roomCode, {
    'nickname': saved.nickname,
    'player_id': saved.playerId,
    'player_token': saved.playerToken,
    'card_face_pack_id': packId,
  });
  Future<void> _enter({
    String? code,
    Json options = const {},
    SavedSession? resume,
  }) async {
    if (_busyRoom) return;
    final reopening = resume != null && session?.playerId == resume.playerId &&
        connection == 'disconnected';
    if (roomState != null && !reopening) throw StateError('请先离开当前房间');
    _busyRoom = true;
    final startGen = _serverGen, startApi = _api;
    final revision = ++_revision;
    bool cancelled() => revision != _revision || startGen != _serverGen;
    try {
      await _flushDepartures(startApi);
      if (cancelled()) return;
      final Json data;
      if (resume != null) {
        data = await _rejoin(startApi, resume);
      } else {
        if (profile == null) await ensureProfile();
        if (cancelled()) return;
        if (nickname.isNotEmpty && nickname != profile?.nickname) {
          await updateProfile({'nickname': nickname});
        }
        if (cancelled()) return;
        final effectiveNick = nickname.isNotEmpty
            ? nickname
            : (profile?.nickname.isNotEmpty == true ? profile!.nickname : '玩家');
        data = await _authorized((a) {
          final body = {
            'nickname': effectiveNick,
            'card_face_pack_id': packId,
            ...options,
            'profile_id': a.profileId,
          };
          return code == null
              ? startApi.createRoom(body, a.profileToken)
              : startApi.joinRoom(code, body, a.profileToken);
        });
      }
      final seat = SavedSession.fromJson({
        ...data,
        'nickname': resume?.nickname ?? nickname,
      });
      if (cancelled()) {
        _depart(startApi, seat);
        return;
      }
      final room = RoomState.fromJson(data['room']);
      savedSession = session = seat;
      _persist();
      _socket = RoomSocketConnection(
        baseUrl: serverUrl,
        session: seat,
        connector: connector,
        rejoinCallback: () async {
          final result = await _rejoin(startApi, session!);
          if (cancelled()) _depart(startApi, SavedSession.fromJson(result));
          return result;
        },
        onStatus: (status) {
          connection = status;
          _notify();
        },
        onRejected: (error) {
          _clearRoom(null);
          _toast(error.message);
        },
        onMessage: handleMessage,
      );
      _snapshot(room);
      unawaited(_socket?.connect());
    } on ApiException catch (e) {
      if (revision == _revision && resume != null && e.invalidSession) {
        _clearRoom(null);
      }
      rethrow;
    } finally {
      _busyRoom = false;
    }
  }

  // Departure credentials outlive server switches and are independent of the
  // resumable seat. Serialize retries so an old leave cannot race a new join.
  final _departures = <String, List<SavedSession>>{};
  final _flushing = <String, Future<void>>{};

  void _saveDepartures(String origin) {
    final seats = _departures[origin]!;
    _save('xcard.departures.$origin',
        seats.isEmpty ? null : seats.map((s) => s.toJson()).toList());
  }

  void _depart(XCardApiClient api, SavedSession seat) {
    final seats = _departures.putIfAbsent(api.baseUrl, () => []);
    seats.add(seat);
    _saveDepartures(api.baseUrl);
    _flushDepartures(api).ignore();
  }

  Future<void> _flushDepartures(XCardApiClient api) {
    final origin = api.baseUrl;
    return _flushing[origin] ??= _drain(api).whenComplete(() {
      _flushing.remove(origin);
    });
  }

  Future<void> _drain(XCardApiClient api) async {
    final origin = api.baseUrl;
    if (!_departures.containsKey(origin)) {
      final stored = await _read('xcard.departures.$origin');
      final seats = _departures.putIfAbsent(origin, () => []);
      if (stored is List) {
        for (final item in stored.whereType<Json>()) {
          try {
            final seat = SavedSession.fromJson(item);
            if (seat.roomCode.isNotEmpty && seat.playerId.isNotEmpty &&
                seat.playerToken.isNotEmpty) {
              seats.add(seat);
            }
          } on TypeError {
            continue;
          }
        }
      }
    }
    final seats = _departures[origin]!;
    while (seats.isNotEmpty) {
      final seat = seats.first;
      try {
        await api.leaveRoom(seat.roomCode, seat.playerId, seat.playerToken);
      } on ApiException catch (e) {
        if (!e.invalidSession && e.status != 403) rethrow;
      }
      seats.removeAt(0);
      _saveDepartures(origin);
    }
  }

  void leaveRoom() {
    final active = ['playing', 'bidding'].contains(roomState?.phase);
    final saved = active && session != null
        ? SavedSession.fromJson({...session!.toJson(), 'departed': true})
        : null;
    final seat = session;
    _socket?.leave();
    if (seat != null) _depart(_api, seat);
    _clearRoom(saved);
  }

  void _clearRoom(SavedSession? saved) {
    _revision++;
    _socket?.dispose();
    _socket = null;
    session = null;
    roomState = null;
    savedSession = saved;
    connection = 'disconnected';
    clockOffset = 0;
    _chat.clear();
    actionEvents.clear();
    selectedCardIds.clear();
    smartNotice = '';
    _persist();
    _notify();
  }

  void equipPack(String id) {
    if (session != null && connection == 'connected') {
      sendAction('set_card_face_pack', {'pack_id': id});
    }
    packId = id;
    _persist();
    _notify();
  }

  void sendAction(String type, [Json data = const {}]) {
    final socket = _socket;
    if (socket == null) throw StateError('尚未加入房间');
    socket.send(
      type,
      type == 'play_cards' && data.isEmpty
          ? {'card_ids': selectedCardIds.toList()}
          : data,
    );
    if ([
      'play_cards',
      'pass_turn',
      'restart_game',
      'request_hint',
      'deal_round',
    ].contains(type)) {
      smartNotice = '';
      _notify();
    }
  }

  double get _now => DateTime.now().millisecondsSinceEpoch / 1000;
  int? remainingTurnSeconds() {
    final deadline = roomState?.turnDeadlineAt;
    return deadline == null
        ? null
        : max(0, (deadline - (_now + clockOffset)).ceil());
  }

  void _addChat(ChatMessage message) {
    _chat[message.id] = message;
    if (_chat.length > 50) _chat.remove(_chat.keys.first);
  }

  void _snapshot(RoomState next) {
    final previous = roomState;
    roomState = next;
    clockOffset = next.serverNow == null ? 0 : next.serverNow! - _now;
    final own = next.players
        .where((p) => p.playerId == session?.playerId)
        .firstOrNull;
    if (own != null && packId != own.cardFacePackId) {
      packId = own.cardFacePackId;
      _persist();
    }
    if (previous?.roomCode != next.roomCode) {
      _chat.clear();
      actionEvents.clear();
      selectedCardIds.clear();
      smartNotice = '';
    }
    for (final m in next.chatHistory) {
      _addChat(m);
    }
    if (previous != null &&
        (next.matchId != previous.matchId ||
            next.phase != previous.phase ||
            next.actionLog.length < previous.actionLog.length ||
            next.actionLog
                .skip(previous.actionLog.length)
                .any((a) => a['action'] == 'deal'))) {
      selectedCardIds.clear();
      smartNotice = '';
    }
    selectedCardIds.retainAll(own?.hand?.map((c) => c.id) ?? const <String>[]);
    if (selectedCardIds.isEmpty) smartNotice = '';
    if (next.phase == 'finished' && previous?.phase != 'finished') {
      unawaited(_refreshProfile());
    }
    _notify();
  }

  void handleMessage(Json message) {
    if (_disposed) return;
    switch (message['type']) {
      case 'room_state':
        _snapshot(RoomState.fromJson(message['state']));
        return;
      case 'chat_message':
        _addChat(ChatMessage.fromJson(message['message']));
      case 'event':
        actionEvents.add(message['event']);
        if (actionEvents.length > 60) actionEvents.removeAt(0);
      case 'hint':
        selectedCardIds
          ..clear()
          ..addAll((message['card_ids'] as List).cast<String>());
        smartNotice = '';
        _toast(selectedCardIds.isEmpty ? '暂无可压过的牌，请选择过牌' : '已选中推荐出牌，可直接打出');
      case 'error':
        _toast(message['message'] ?? '操作失败');
      default:
        return;
    }
    _notify();
  }

  void toggleCard(String id) {
    if (!selectedCardIds.add(id)) selectedCardIds.remove(id);
    smartNotice = '';
    _notify();
  }

  void clearSelection() {
    selectedCardIds.clear();
    smartNotice = '';
    _notify();
  }

  void applySweepSelection(List<PlayingCard> cards) {
    final room = roomState;
    if (room == null || cards.isEmpty) return;
    final result = smartSelectFromSweep(
      cards,
      room.currentTrickPlay?.evaluated,
      room.rule,
    );
    smartNotice = '';
    if (result.smartMatched) {
      selectedCardIds
        ..clear()
        ..addAll(result.cardIds);
      smartNotice = '✦ 智能识别：${result.label} (${result.cardIds.length}张)';
      _toast(smartNotice);
    } else if (selectedCardIds.containsAll(result.cardIds)) {
      selectedCardIds.removeAll(result.cardIds);
    } else {
      selectedCardIds.addAll(result.cardIds);
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    _connectSeq++;
    _socket?.dispose();
    if (_ownsClient) _client.close();
    _toasts.close();
    super.dispose();
  }
}
