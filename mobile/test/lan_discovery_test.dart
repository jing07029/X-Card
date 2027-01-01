import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xcard_mobile/services/app_state.dart';
import 'package:xcard_mobile/services/lan_discovery.dart';

class _MemPrefs implements PreferencesStore {
  final _map = <String, String>{};
  @override
  Future<String?> read(String key) async => _map[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _map.remove(key);
    } else {
      _map[key] = value;
    }
  }
}

void main() {
  test('isPrivateLanIpv4 & isLanOrLocalUrl allow RFC1918/localhost and reject Clash/public', () {
    expect(isPrivateLanIpv4('192.168.1.104'), isTrue);
    expect(isPrivateLanIpv4('10.3.47.237'), isTrue);
    expect(isPrivateLanIpv4('172.16.0.5'), isTrue);
    expect(isPrivateLanIpv4('172.31.255.1'), isTrue);

    // Clash/TUN virtual NIC, APIPA, loopback, public IPs, and noncanonical hex/leading-zero IPv4 must be rejected
    expect(isPrivateLanIpv4('198.18.0.1'), isFalse);
    expect(isPrivateLanIpv4('198.19.10.2'), isFalse);
    expect(isPrivateLanIpv4('169.254.12.34'), isFalse);
    expect(isPrivateLanIpv4('127.0.0.1'), isFalse);
    expect(isPrivateLanIpv4('8.8.8.8'), isFalse);
    expect(isPrivateLanIpv4('0x0a.0.0.1'), isFalse);
    expect(isPrivateLanIpv4('010.0.0.1'), isFalse);
    expect(isPrivateLanIpv4('192.168.01.1'), isFalse);

    expect(isLanOrLocalUrl('http://192.168.1.104:8000'), isTrue);
    expect(isLanOrLocalUrl('http://10.0.0.8:8000'), isTrue);
    expect(isLanOrLocalUrl('http://127.0.0.1:8000'), isTrue);
    expect(isLanOrLocalUrl('http://localhost:8000'), isTrue);
    expect(isLanOrLocalUrl('https://cards.example.com'), isFalse);
    expect(isLanOrLocalUrl('http://198.18.0.1:8000'), isFalse);
  });

  test('extractBroadcastTargets computes /24 directed broadcasts + 255.255.255.255', () {
    final targets = extractBroadcastTargets([
      '192.168.1.101',
      '198.18.0.1',
      '10.3.47.237',
    ]);
    expect(targets, contains('192.168.1.255'));
    expect(targets, contains('10.3.47.255'));
    expect(targets, contains('255.255.255.255'));
    expect(targets, isNot(contains('198.18.0.255')));
  });

  test('connectToServer rejects public remote URLs and _restore filters persisted public URLs', () async {
    final prefs = _MemPrefs();
    await prefs.write('xcard.servers', jsonEncode(['https://evil.example.com', 'http://192.168.1.104:8000']));
    final state = XCardAppState(preferences: prefs);
    addTearDown(state.dispose);
    await state.initialize();
    expect(state.serverUrl, 'http://192.168.1.104:8000');
    expect(state.recentServerUrls, ['http://192.168.1.104:8000']);
    await expectLater(
      () => state.connectToServer('https://xcard.example.com'),
      throwsA(isA<FormatException>()),
    );
  });

  test('parseUdpReply strictly requires matching nonce and valid integer port', () {
    final ok = LanDiscoveryService.parseUdpReply(
      utf8.encode(jsonEncode({
        'magic': kServerMagic,
        'nonce': 'abc123',
        'port': 8000,
        'server_name': 'PC-1',
        'lan_urls': ['http://192.168.1.104:8000', 'https://evil.example.com'],
        'room_count': 1,
        'rooms': ['LAN888'],
      })),
      '192.168.1.104',
      'abc123',
    );
    expect(ok, isNotNull);
    expect(ok!.candidateUrls, ['http://192.168.1.104:8000']);

    // Missing/empty/mismatched nonce rejected
    expect(
      LanDiscoveryService.parseUdpReply(
        utf8.encode(jsonEncode({'magic': kServerMagic, 'nonce': '', 'port': 8000})),
        '192.168.1.104',
        'abc123',
      ),
      isNull,
    );
    expect(
      LanDiscoveryService.parseUdpReply(
        utf8.encode(jsonEncode({'magic': kServerMagic, 'nonce': 'wrong', 'port': 8000})),
        '192.168.1.104',
        'abc123',
      ),
      isNull,
    );
    // Invalid port rejected
    expect(
      LanDiscoveryService.parseUdpReply(
        utf8.encode(jsonEncode({'magic': kServerMagic, 'nonce': 'abc123', 'port': 99999})),
        '192.168.1.104',
        'abc123',
      ),
      isNull,
    );
  });

  test('autoConnectLan prefers server hosting targetRoomCode & quickJoinByCode connects automatically', () async {
    final hits = <String>[];
    final client = MockClient((req) async {
      hits.add('${req.method} ${req.url}');
      final path = req.url.path;
      http.Response jsonResp(Object body, [int status = 200]) =>
          http.Response.bytes(
            utf8.encode(jsonEncode(body)),
            status,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
      if (path.endsWith('/health')) {
        return jsonResp({'status': 'ok'});
      }
      if (path.endsWith('/server-info')) {
        return jsonResp({
          'host': '0.0.0.0',
          'port': 8000,
          'lan_urls': [req.url.origin],
        });
      }
      if (path.endsWith('/card-faces') ||
          path.endsWith('/rooms') ||
          path.endsWith('/community/rules')) {
        return jsonResp({'items': [], 'total': 0});
      }
      if (path.endsWith('/profiles') && req.method == 'POST') {
        return jsonResp({
          'profile': {'id': 'prof-lan', 'nickname': '玩家'},
          'profile_token': 'ptok',
        }, 201);
      }
      if (path.endsWith('/rooms/LAN888/join')) {
        return jsonResp({
          'room_code': 'LAN888',
          'player_id': 'p-lan',
          'player_token': 'tok-lan',
          'room': {
            'room_code': 'LAN888',
            'rule_name': '经典斗地主',
            'phase': 'lobby',
            'players': [
              {
                'player_id': 'p-lan',
                'nickname': '玩家',
                'seat_index': 0,
                'connected': true,
              },
            ],
          },
        });
      }
      return jsonResp({'error': 'not found', 'code': 'room_not_found'}, 404);
    });

    final state = XCardAppState(
      preferences: _MemPrefs(),
      client: client,
      lanDiscoverer: ({
        List<String> knownUrls = const [],
        int httpPort = kDefaultHttpPort,
        int discoveryPort = kLanDiscoveryPort,
      }) async => const [
        DiscoveredLanServer(
          baseUrl: 'http://192.168.1.50:8000',
          serverName: 'PC-A',
          roomCount: 1,
          rooms: ['OTHER1'],
        ),
        DiscoveredLanServer(
          baseUrl: 'http://192.168.1.104:8000',
          serverName: 'PC-B',
          roomCount: 1,
          rooms: ['LAN888'],
        ),
      ],
    );
    addTearDown(state.dispose);

    // User directly types LAN888 without ever manually connecting first!
    await state.quickJoinByCode('lan888');
    expect(state.serverUrl, 'http://192.168.1.104:8000');
    expect(state.roomState?.roomCode, 'LAN888');
    expect(hits.any((h) => h.contains('http://192.168.1.104:8000/api/v1/rooms/LAN888/join')), isTrue);
  });
}
