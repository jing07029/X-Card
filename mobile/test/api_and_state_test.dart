import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xcard_mobile/models/room_model.dart';
import 'package:xcard_mobile/models/rule_model.dart';
import 'package:xcard_mobile/services/api_client.dart';
import 'package:xcard_mobile/services/app_state.dart';
import 'package:xcard_mobile/services/media_urls.dart';
import 'package:xcard_mobile/services/room_socket.dart';

const base = 'http://127.0.0.1:8000';
http.Response response(Json data, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), status);
Json body(http.Request request) => jsonDecode(utf8.decode(request.bodyBytes));

class BrokenPrefs implements PreferencesStore {
  @override
  Future<String?> read(String key) async => throw StateError('blocked');
  @override
  Future<void> write(String key, String? value) async =>
      throw StateError('blocked');
}

class Channel extends Fake implements WebSocketChannel {
  final incoming = StreamController<dynamic>();
  @override
  Stream<dynamic> get stream => incoming.stream;
  @override
  final Sink sink = Sink();
  @override
  int? closeCode;
  @override
  Future<void> get ready => Future.value();
}

class Sink extends Fake implements WebSocketSink {
  final sent = <Json>[];
  bool closed = false;
  @override
  void add(dynamic data) {
    if (closed) throw StateError('closed');
    sent.add(jsonDecode(data));
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
  }
}

class HangingClient extends Fake implements HttpClient {
  final request = Completer<HttpClientRequest>();
  bool aborted = false;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => request.future;
  @override
  void close({bool force = false}) {
    aborted = force;
    if (force) request.completeError(const SocketException('aborted'));
  }
}

class MemoryPrefs implements PreferencesStore {
  final values = <String, String?>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    values[key] = value;
  }
}

class Server {
  Future<http.Response>? Function(http.Request)? intercept;
  int created = 0, reads = 0;
  int? failure;
  final pending = <Completer<http.Response>>[];
  final requests = <http.Request>[];
  final sockets = <Channel>[];
  String phase = 'playing';
  Json profile(String nickname) => {
    'profile': {'id': 'p$created', 'nickname': nickname},
    'profile_token': 't$created',
  };
  Future<http.Response> handle(http.Request req) async {
    requests.add(req);
    final intercepted = intercept?.call(req);
    if (intercepted != null) return intercepted;
    final path = req.url.path.substring('/api/v1'.length);
    switch (path) {
      case '/health':
        return response({'status': 'ok'});
      case '/server-info':
        return response({'port': 8000});
      case '/card-faces':
        return response({
          'items': [
            {'id': 'base'},
          ],
        });
      case '/profiles':
        created++;
        return response(profile('玩家'), 201);
      case '/community/rules':
        if (req.method == 'POST') return response({'id': 'published'}, 201);
        final params = req.url.queryParameters;
        if (params['official_only'] == 'true') {
          return response({
            'items': [
              {'id': params['offset'] == null ? 'official1' : 'official2'},
            ],
            'total': 2,
          });
        }
        return response({
          'items': List.generate(50, (i) => {'id': 'r$i'}),
          'total': 88,
        });
      case '/rooms':
        if (req.method == 'GET') {
          return response({
            'items': [
              {'room_code': 'DEMO'},
            ],
          });
        }
        return response(seat());
      case '/rooms/ABCD/leave':
        return response({'left': true});
      case '/rooms/ABCD/join':
        return response(seat());
      default:
        if (path.startsWith('/profiles/')) {
          if (req.method == 'GET') reads++;
          if (pending.isNotEmpty) return pending.removeAt(0).future;
          if (failure != null) {
            return response({
              'code': failure == 401 ? 'unauthorized' : 'forbidden',
              'error': 'problem',
            }, failure!);
          }
          return response(profile('玩家'));
        }
        throw StateError(path);
    }
  }

  Json seat() => {
    'room_code': 'ABCD',
    'player_id': 'seat',
    'player_token': 'secret',
    'room': {
      'room_code': 'ABCD',
      'phase': phase,
      'server_now': 100,
      'turn_deadline_at': 125,
      'players': [
        {'player_id': 'seat', 'hand': []},
        {'player_id': 'other', 'hand_count': 9},
      ],
    },
  };
  Future<XCardAppState> start([PreferencesStore? prefs]) async {
    final app = XCardAppState(
      client: MockClient(handle),
      preferences: prefs ?? BrokenPrefs(),
      connector: (uri) {
        final channel = Channel();
        sockets.add(channel);
        return channel;
      },
    );
    addTearDown(app.dispose);
    await app.connectToServer(base);
    return app;
  }
}

void main() {
  test('offline departure persists across restart and precedes resume', () async {
    final prefs = MemoryPrefs(), server = Server();
    final app = await server.start(prefs);
    await app.createRoom();
    server.sockets.single.closeCode = 4409;
    await server.sockets.single.incoming.close();
    var attempts = 0;
    server.intercept = (req) {
      if (!req.url.path.endsWith('/leave')) return null;
      attempts++;
      if (attempts == 1) return Future.value(response({}, 503));
      return null;
    };
    app.leaveRoom();
    await Future<void>.delayed(Duration.zero);
    expect(app.savedSession!.departed, isTrue);
    final restored = await server.start(prefs);
    expect(attempts, 2);
    expect(restored.savedSession!.departed, isTrue);
    await restored.resumeSavedSession();
    expect(restored.session!.departed, isFalse);
  });

  for (final operation in ['create', 'join', 'resume']) {
    test('cancelled $operation cleans up credentials on original server', () async {
      final server = Server(), app = await server.start();
      if (operation == 'resume') {
        await app.createRoom();
        app.leaveRoom();
        await Future<void>.delayed(Duration.zero);
      }
      final pending = Completer<http.Response>(), sent = Completer<void>();
      server.intercept = (req) {
        if (req.method == 'POST' && req.url.path.contains('/rooms') &&
            !req.url.path.endsWith('/leave')) {
          sent.complete();
          return pending.future;
        }
        return null;
      };
      final entry = switch (operation) {
        'create' => app.createRoom(),
        'join' => app.joinRoom('ABCD'),
        _ => app.resumeSavedSession(),
      };
      await sent.future;
      app.leaveRoom();
      await app.connectToServer('http://192.168.1.200:8000');
      pending.complete(response(server.seat()));
      await entry;
      await Future<void>.delayed(Duration.zero);
      final last = server.requests.last;
      expect(last.url.toString(), '$base/api/v1/rooms/ABCD/leave');
      expect(body(last), {'player_id': 'seat', 'player_token': 'secret'});
      expect(app.session, isNull);
    });
  }

  test('replacement keeps table visible until explicit resume', () async {
    final server = Server(), app = await server.start();
    await app.createRoom();
    server.sockets.single.closeCode = 4409;
    await server.sockets.single.incoming.close();
    expect(app.connection, 'disconnected');
    expect(app.roomState, isNotNull);
    await app.resumeSavedSession();
    expect(server.sockets, hasLength(2));
    expect(body(server.requests.last)['player_token'], 'secret');
  });

  test('server switch aborts mutations waiting for credentials', () async {
    final server = Server(), app = await server.start();
    app.profileAuth = null;
    app.profile = null;
    final gate = Completer<http.Response>();
    server.intercept = (req) => req.url.origin == base &&
        req.url.path.endsWith('/profiles') ? gate.future : null;
    final operations = [
      app.updateProfile({}), app.uploadAvatar([1], 'x.png'),
      app.deleteAvatar(), app.publishRule({}),
    ];
    await app.connectToServer('http://192.168.1.200:8000');
    final count = server.requests.length;
    gate.complete(response(server.profile('old')));
    await Future.wait(operations.map((f) => expectLater(f, throwsStateError)));
    expect(server.requests, hasLength(count));
    expect(app.profile!.nickname, isNot('old'));
  });

  test('read during reset cannot cancel it or overwrite new identity', () async {
    final server = Server(), app = await server.start();
    final post = Completer<http.Response>(), get = Completer<http.Response>();
    server.intercept = (req) => req.method == 'POST' ? post.future : get.future;
    final reset = app.resetProfile(), read = app.loadProfile();
    post.complete(response({
      'profile': {'id': 'new', 'nickname': 'new'}, 'profile_token': 'fresh',
    }));
    await reset;
    get.complete(response(server.profile('stale')));
    await read;
    expect(app.profileAuth!.profileToken, 'fresh');
    expect(app.profile!.id, 'new');
  });

  test('newer same-server rules win', () async {
    final server = Server(), app = await server.start();
    final gate = Completer<http.Response>();
    server.intercept = (req) => gate.future;
    final old = app.refreshRules();
    await Future<void>.delayed(Duration.zero);
    server.intercept = null;
    await app.refreshRules();
    gate.complete(response({'items': [], 'total': 0}));
    await old;
    expect(app.rules, hasLength(52));
  });

  test('create retries a deleted pack and saves confirmed base', () async {
    final server = Server(), prefs = MemoryPrefs();
    final app = await server.start(prefs);
    app.equipPack('gone');
    final packs = <String>[];
    server.intercept = (req) {
      if (req.method != 'POST' || !req.url.path.endsWith('/rooms')) return null;
      packs.add(body(req)['card_face_pack_id']);
      return packs.length == 1
          ? Future.value(response({'code': 'pack_not_found'}, 404)) : null;
    };
    await app.createRoom();
    expect(packs, ['gone', 'base']);
    await Future<void>.delayed(Duration.zero);
    expect(jsonDecode(prefs.values['xcard.$base']!)['pack'], 'base');
  });

  test('match change clears identical hand and notice', () async {
    final server = Server(), app = await server.start();
    await app.createRoom();
    final room = server.seat()['room'];
    room['players'][0]['hand'] = [{'id': 'same'}];
    void snapshot(String id) => app.handleMessage({
      'type': 'room_state', 'state': {...room as Json, 'match_id': id},
    });
    snapshot('one');
    app.toggleCard('same');
    app.smartNotice = 'old';
    snapshot('one');
    expect(app.selectedCardIds, contains('same'));
    snapshot('two');
    expect(app.selectedCardIds, isEmpty);
    expect(app.smartNotice, isEmpty);
  });

  test('card, community, validation and public room routes', () async {
    final calls = <String>[];
    final api = XCardApiClient(
      base,
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        expect(req.headers['X-Profile-Token'], isNull);
        if (req.url.path.endsWith('/community/rules')) {
          expect(req.url.queryParameters, {
            'q': '中文',
            'players': '3',
            'dealing_mode': 'auto_deal',
            'judging_mode': 'auto_judge',
            'sort': 'popular',
            'limit': '10',
            'offset': '5',
            'tag': 'a b',
            'official_only': 'false',
          });
        }
        if (req.url.path.endsWith('/validate')) {
          expect(body(req), defaultRuleJson());
          return response({
            'code': 'validation_error',
            'errors': ['bad rule'],
          }, 400);
        }
        return response({
          'id': 'x',
          'kinds': [
            {'kind': 'A', 'label_zh': '尖'},
          ],
          'items': [],
          'name': 'custom',
          'room_code': 'ABCD',
        });
      }),
    );
    expect((await api.cardKinds()).single.labelZh, '尖');
    await api.createPack('a', 'b');
    await api.getPack('x');
    await api.uploadFace('x', 'SJ', [2], 'a.png');
    await api.deleteFace('x', 'SJ');
    await api.deletePack('x');
    await api.listCommunityRules(
      q: '中文',
      players: 3,
      dealingMode: 'auto_deal',
      judgingMode: 'auto_judge',
      sort: 'popular',
      limit: 10,
      offset: 5,
      tag: 'a b',
      officialOnly: false,
    );
    await api.getCommunityRule('x');
    await api.likeRule('x');
    expect((await api.downloadRule('x'))['name'], 'custom');
    expect((await api.getRoom('ABCD')).roomCode, 'ABCD');
    await expectLater(
      api.validateRule(defaultRuleJson()),
      throwsA(
        isA<ApiException>().having((e) => e.errors, 'errors', ['bad rule']),
      ),
    );
    expect(calls, [
      'GET /api/v1/cards/kinds',
      'POST /api/v1/card-faces',
      'GET /api/v1/card-faces/x',
      'POST /api/v1/card-faces/x/faces/SJ',
      'DELETE /api/v1/card-faces/x/faces/SJ',
      'DELETE /api/v1/card-faces/x',
      'GET /api/v1/community/rules',
      'GET /api/v1/community/rules/x',
      'POST /api/v1/community/rules/x/like',
      'POST /api/v1/community/rules/x/download',
      'GET /api/v1/rooms/ABCD',
      'POST /api/v1/rules/validate',
    ]);
  });
  testWidgets(
    'normal replacement does not retry and leave tolerates lost sinks',
    (tester) async {
      final channel = Channel();
      int joins = 0;
      final socket = RoomSocketConnection(
        baseUrl: base,
        session: const SavedSession(),
        connector: (_) => channel,
        rejoinCallback: () async {
          joins++;
          return {};
        },
        onMessage: (_) {},
      );
      await socket.connect();
      channel.closeCode = 1000;
      unawaited(channel.incoming.close());
      await tester.pump();
      await tester.pump(const Duration(minutes: 2));
      expect(joins, 0);
      socket.leave();
      socket.dispose();
    },
  );
  testWidgets('rejoin backs off to 30 seconds and stops on invalid token', (
    tester,
  ) async {
    final channel = Channel();
    int attempts = 0;
    String? code;
    final socket = RoomSocketConnection(
      baseUrl: base,
      session: const SavedSession(),
      connector: (_) => channel,
      rejoinCallback: () async {
        attempts++;
        throw ApiException(
          'failure',
          code: attempts == 7 ? 'invalid_token' : 'transient',
        );
      },
      onMessage: (_) {},
      onRejected: (e) => code = e.code,
    );
    await socket.connect();
    unawaited(channel.incoming.close());
    await tester.pump();
    for (final delay in [1, 2, 4, 8, 16, 30, 30]) {
      final before = attempts;
      await tester.pump(Duration(milliseconds: delay * 1000 - 1));
      expect(attempts, before);
      await tester.pump(const Duration(milliseconds: 1));
      expect(attempts, before + 1);
    }
    expect(code, 'invalid_token');
    await tester.pump(const Duration(minutes: 2));
    expect(attempts, 7);
    socket.dispose();
  });
  test('rule defaults and complete mutable editor round trip', () {
    final draft = defaultRuleJson();
    draft['dealing']['mode'] = 'manual_draw';
    draft['dealing']['allow_manual_draw'] = null;
    draft['timing'].addAll({
      'enabled': true,
      'locked': true,
      'turn_seconds': 25,
    });
    draft['judging']['reveal_hands_on_finish'] = false;
    final model = RuleDefinition.fromJson(draft);
    draft['dealing']['allow_manual_draw'] = true;
    expect(model.toJson(), draft);
    expect(timerLabel(model), '官方固定 25s');
    expect(timerLabel(const RuleDefinition()), '不限时');
    expect(
      timerLabel(const RuleDefinition(timing: TimingConfig(enabled: true))),
      '30s',
    );
    expect(DealingConfig.fromJson({}).initialHandSize, 17);
  });
  test('origin validation', () {
    expect(
      normalizeBaseUrl(' https://Example.org:8443/// '),
      'https://example.org:8443',
    );
    expect(normalizeBaseUrl('http://[::1]:8000/'), 'http://[::1]:8000');
    for (final s in [
      'ws://host',
      'http://',
      'https://user@example.org',
      'http://x:0',
      'http://x:65536',
      'http://.bad',
      'https://x?q',
      'http://x/path',
      'https://x#',
      'https://x y',
    ]) {
      expect(() => normalizeBaseUrl(s), throwsFormatException, reason: s);
    }
  });
  test('raw media allowlist before URI normalization', () {
    String face(String raw) => resolveFaceUrl(base, 'Q', {'Q': raw});
    const fallback = '$base/assets/base_deck/Q.svg';
    for (final path in [
      '/assets/gemini_starry_catgirl/Q.webp',
      '/uploads/card_faces/abc/Q.webp?v=2',
      '/assets/base_deck/K.svg',
    ]) {
      expect(face(path), '$base$path');
      expect(face('$base$path'), '$base$path');
    }
    for (final bad in [
      '//evil/assets/base_deck/X',
      'https://evil/uploads/card_faces/X',
      'http://user@127.0.0.1:8000/assets/base_deck/K.svg',
      '/uploads/avatars/X.webp',
      '/assets/other/X',
      '/assets/base_deck/./K',
      '/assets/base_deck/../base_deck/K',
      '/assets/base_deck/.\t./base_deck/K',
      '/assets/base_deck/%2e%2e/K',
      '/assets/base_deck/%252e/K',
      '/assets/base_deck/%2Fbad',
      '/assets/base_deck/a%5cb',
      '/assets/base_deck/\\bad',
      '/assets/base_deck/\x7f',
      '/assets/base_deck/%00',
    ]) {
      expect(face(bad), fallback, reason: bad);
    }
    expect(resolveFaceUrl(base, '../', {}), '$base/assets/base_deck/A.svg');
    expect(resolveAvatarUrl(base, 'preset:crown'), 'preset:crown');
    expect(
      resolveAvatarUrl(base, '/uploads/avatars/x-1_A.webp'),
      '$base/uploads/avatars/x-1_A.webp',
    );
    for (final bad in [
      null,
      'preset:unknown',
      '/uploads/avatars/../x.webp',
      '$base/uploads/avatars/x.webp',
      '/uploads/avatars/x.webp?q',
      '/uploads/avatars/x.svg',
      '/uploads/avatars/a%2f.webp',
    ]) {
      expect(resolveAvatarUrl(base, bad), isNull);
    }
  });
  test('profile headers, multipart, and single base retry', () async {
    final requests = <http.Request>[];
    final api = XCardApiClient(
      base,
      client: MockClient((req) async {
        requests.add(req);
        if (req.url.path.endsWith('/join') &&
            body(req)['card_face_pack_id'] == 'gone') {
          return response({'code': 'pack_not_found'}, 404);
        }
        return response({
          'profile': {'id': 'p'},
        });
      }),
    );
    await api.updateProfile('p', 'token', {'nickname': '名字'});
    await api.uploadAvatar('p', 'token', [1, 2, 3], 'x.png');
    await api.deleteAvatar('p', 'token');
    await api.publishRule({'author_profile_id': 'p'}, 'token');
    await api.createRoom({'profile_id': 'p'}, 'token');
    final data = {'profile_id': 'p', 'card_face_pack_id': 'gone'};
    await api.joinRoom('ABCD', data, 'token');
    expect(requests.map((r) => r.method), [
      'PUT',
      'POST',
      'DELETE',
      'POST',
      'POST',
      'POST',
      'POST',
    ]);
    expect(requests[1].body, contains('name="file"'));
    expect(requests[1].url.path, '/api/v1/profiles/p/avatar');
    for (final req in requests) {
      expect(req.headers['X-Profile-Token'], 'token');
      expect(req.body, isNot(contains('profile_token')));
    }
    expect(data['card_face_pack_id'], 'gone');
    expect(body(requests.last)['card_face_pack_id'], 'base');
  });
  test(
    'blocked storage retains identity and independently paged official rules',
    () async {
      final server = Server(), app = await server.start();
      expect(app.serverInfo!.port, 8000);
      expect(app.rules, hasLength(52));
      expect(app.rules.first.id, 'official1');
      expect(app.openRooms.single.roomCode, 'DEMO');
      await app.connectToServer('http://192.168.1.200:8000');
      expect(app.profileAuth!.profileId, 'p2');
      await app.connectToServer(base);
      expect(app.profileAuth!.profileToken, 't1');
      expect(server.created, 2);
    },
  );
  for (final status in [401, 403]) {
    test('reset after $status preserves seat', () async {
      final server = Server(), app = await server.start();
      await app.createRoom();
      server.failure = status;
      await expectLater(
        app.updateProfile({'bio': 'a'}),
        throwsA(isA<ApiException>()),
      );
      expect(app.profileAuthError, isNotNull);
      await app.resetProfile();
      expect(app.profileAuth!.profileToken, 't2');
      expect(app.profileAuthError, isNull);
      expect(app.savedSession!.playerToken, 'secret');
      expect(app.session!.playerId, 'seat');
    });
  }
  test('late response cannot overwrite newer profile', () async {
    final server = Server(), app = await server.start();
    final old = Completer<http.Response>(), newer = Completer<http.Response>();
    server.pending.addAll([old, newer]);
    final first = app.loadProfile(), second = app.loadProfile();
    newer.complete(response(server.profile('new')));
    await second;
    old.complete(response(server.profile('old')));
    await first;
    expect(app.profile!.nickname, 'new');
  });
  test('publish survives failed stats refresh', () async {
    final server = Server(), app = await server.start();
    server.failure = 500;
    expect(
      (await app.publishRule({'rule_definition': defaultRuleJson()})).id,
      'published',
    );
    expect(server.reads, 1);
  });
  for (final phase in ['playing', 'bidding', 'lobby', 'finished']) {
    test('leave during $phase and resume active seats', () async {
      final server = Server()..phase = phase;
      final app = await server.start();
      await app.joinRoom('abcd');
      await Future<void>.delayed(Duration.zero);
      expect(app.roomState!.players.last.hand, isNull);
      expect(app.roomState!.players.first.hand, isEmpty);
      expect(app.remainingTurnSeconds(), 25);
      app.equipPack('new');
      app.leaveRoom();
      expect(server.sockets.first.sink.sent.map((m) => m['type']), [
        'set_card_face_pack',
        'leave_room',
      ]);
      if (phase == 'playing' || phase == 'bidding') {
        expect(app.savedSession!.departed, isTrue);
        await app.resumeSavedSession();
        expect(body(server.requests.last)['player_token'], 'secret');
        expect(server.requests.last.headers['X-Profile-Token'], isNull);
        expect(app.savedSession!.departed, isFalse);
      } else {
        expect(app.savedSession, isNull);
      }
    });
  }
  test(
    'finish transition refreshes once, chat deduplicates and caps at 50',
    () async {
      final server = Server(), app = await server.start();
      await app.createRoom();
      server.phase = 'finished';
      for (int i = 0; i < 2; i++) {
        app.handleMessage({
          'type': 'room_state',
          'state': server.seat()['room'],
        });
      }
      await Future<void>.delayed(Duration.zero);
      expect(server.reads, 1);
      for (int i = 0; i < 55; i++) {
        app.handleMessage({
          'type': 'chat_message',
          'message': {'id': '$i'},
        });
      }
      app.handleMessage({
        'type': 'chat_message',
        'message': {'id': '54'},
      });
      expect(app.chatMessages, hasLength(50));
      expect(app.chatMessages.first.id, '5');
    },
  );
  for (final timeout in [true, false]) {
    testWidgets('hung upgrade aborts on timeout=$timeout', (tester) async {
      final client = HangingClient();
      final socket = RoomSocketConnection(
        baseUrl: base, session: const SavedSession(roomCode: 'ABCD'),
        clientFactory: () => client, rejoinCallback: () async => {},
        onMessage: (_) {},
      );
      final connecting = socket.connect();
      await tester.pump();
      if (timeout) {
        await tester.pump(const Duration(seconds: 20));
      } else {
        socket.dispose();
      }
      expect(client.aborted, isTrue);
      await tester.pump();
      await connecting;
      socket.dispose();
    });
  }

  testWidgets('1011 backs off until pong and 4409 stops', (tester) async {
    final channels = <Channel>[];
    final socket = RoomSocketConnection(
      baseUrl: base, session: const SavedSession(roomCode: 'ABCD'),
      connector: (_) {
        final channel = Channel();
        channels.add(channel);
        return channel;
      },
      rejoinCallback: () async => {'room': {}},
      onMessage: (_) {},
    );
    await socket.connect();
    Future<void> drop(int code) async {
      channels.last.closeCode = code;
      unawaited(channels.last.incoming.close());
      await tester.pump();
    }
    await drop(1011);
    await tester.pump(const Duration(seconds: 1));
    expect(channels, hasLength(2));
    await drop(1011);
    await tester.pump(const Duration(seconds: 1));
    expect(channels, hasLength(2));
    await tester.pump(const Duration(seconds: 1));
    expect(channels, hasLength(3));
    channels.last.incoming.add(jsonEncode({'type': 'pong'}));
    await tester.pump();
    await drop(1011);
    await tester.pump(const Duration(seconds: 1));
    expect(channels, hasLength(4));
    await drop(4409);
    await tester.pump(const Duration(minutes: 1));
    expect(channels, hasLength(4));
    socket.dispose();
  });

  testWidgets('heartbeat, timeout, rejoin, auth rejection and disposal', (
    tester,
  ) async {
    final sockets = <Channel>[];
    final statuses = <String>[];
    int joins = 0;
    final socket = RoomSocketConnection(
      baseUrl: 'https://example.org',
      session: const SavedSession(
        roomCode: 'ABCD',
        playerId: 'seat',
        playerToken: 'a+b',
      ),
      connector: (uri) {
        final channel = Channel();
        sockets.add(channel);
        return channel;
      },
      rejoinCallback: () async {
        joins++;
        return {'room': {}};
      },
      onMessage: (_) {},
      onStatus: statuses.add,
    );
    await socket.connect();
    expect(socket.uri.scheme, 'wss');
    expect(socket.uri.path, '/ws/rooms/ABCD');
    expect(socket.uri.queryParameters, {'player_id': 'seat', 'token': 'a+b'});
    await tester.pump(const Duration(seconds: 65));
    expect(sockets.first.sink.sent, hasLength(3));
    expect(statuses.last, 'reconnecting');
    await tester.pump(const Duration(seconds: 1));
    expect(joins, 1);
    expect(sockets, hasLength(2));
    sockets.last.closeCode = 4403;
    unawaited(sockets.last.incoming.close());
    await tester.pump();
    expect(statuses.last, 'rejected');
    await tester.pump(const Duration(minutes: 1));
    expect(joins, 1);
    socket.leave();
  });
}
