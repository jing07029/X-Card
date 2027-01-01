import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'api_client.dart';

const int kLanDiscoveryPort = 41975;
const int kDefaultHttpPort = 8000;
const String kDiscoverMagic = 'XCARD_DISCOVER_V1';
const String kServerMagic = 'XCARD_SERVER_V1';

final _decimalOctet = RegExp(r'^(0|[1-9][0-9]{0,2})$');

/// Metadata for a discovered LAN X-Card server.
class DiscoveredLanServer {
  final String baseUrl;
  final String serverName;
  final int roomCount;
  final List<String> rooms;
  final String via; // 'udp' | 'cached' | 'lan_scan'

  const DiscoveredLanServer({
    required this.baseUrl,
    this.serverName = '局域网主机',
    this.roomCount = 0,
    this.rooms = const [],
    this.via = 'udp',
  });
}

typedef LanDiscoverer =
    Future<List<DiscoveredLanServer>> Function({
      List<String> knownUrls,
      int httpPort,
      int discoveryPort,
    });

/// Returns true only for canonical dotted-decimal private RFC1918 IPv4 LAN
/// addresses. Rejects hex/octal/leading-zero octets, Clash/TUN (198.18.0.0/15),
/// APIPA (169.254.0.0/16), loopback (127.0.0.0/8), and public Internet IPs.
bool isPrivateLanIpv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final part in parts) {
    if (!_decimalOctet.hasMatch(part)) return false;
    final value = int.parse(part);
    if (value < 0 || value > 255) return false;
    octets.add(value);
  }
  final a = octets[0], b = octets[1];
  if (a == 10) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 192 && b == 168) return true;
  return false;
}

/// Validates that a server URL belongs strictly to localhost or a private LAN.
bool isLanOrLocalUrl(String rawUrl) {
  try {
    final normalized = normalizeBaseUrl(rawUrl);
    final uri = Uri.parse(normalized);
    final host = uri.host.toLowerCase();
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      return true;
    }
    return isPrivateLanIpv4(host);
  } on FormatException {
    return false;
  }
}

/// Computes unique /24 directed broadcast targets for private LAN interfaces
/// plus the global limited broadcast address `255.255.255.255`.
List<String> extractBroadcastTargets(Iterable<String> localIpv4s) {
  final targets = <String>{};
  for (final ip in localIpv4s) {
    if (!isPrivateLanIpv4(ip)) continue;
    final parts = ip.split('.');
    targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
  }
  targets.add('255.255.255.255');
  return targets.toList(growable: false);
}

/// Three-layer zero-config LAN server discovery:
/// 1. UDP broadcast probe on port 41975 (~50–300ms instant hit)
/// 2. Parallel health probe on previously known LAN URLs & loopback (USB debug)
/// 3. Fast /24 Wi-Fi subnet TCP port 8000 sweep (~1.2s fallback if UDP blocked)
///
/// Uses a dedicated short-lived [http.Client] per discovery operation (unless
/// an explicit test [client] is supplied) and closes it on completion so
/// timed-out probes never accumulate on the app's long-lived HTTP client.
class LanDiscoveryService {
  static Future<List<DiscoveredLanServer>> discover({
    List<String> knownUrls = const [],
    int httpPort = kDefaultHttpPort,
    int discoveryPort = kLanDiscoveryPort,
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final localIps = await _localLanIpv4s();

      // Run Layer 1 (UDP broadcast) & Layer 2 (known LAN URLs) in parallel.
      final results = await Future.wait<List<DiscoveredLanServer>>([
        _discoverViaUdp(
          localIps: localIps,
          discoveryPort: discoveryPort,
          httpClient: httpClient,
        ),
        _probeKnownUrls(
          knownUrls: knownUrls,
          httpClient: httpClient,
        ),
      ]);

      final found = <String, DiscoveredLanServer>{};
      for (final list in results) {
        for (final srv in list) {
          _mergeServer(found, srv);
        }
      }

      // Layer 3: Only sweep the Wi-Fi /24 subnet if Layers 1 & 2 found no real LAN host.
      final hasRealLan = found.values.any((s) => !_isLoopbackUrl(s.baseUrl));
      if (!hasRealLan && localIps.isNotEmpty) {
        final scanned = await _scanLanSubnets(
          localIps: localIps,
          httpPort: httpPort,
          httpClient: httpClient,
        );
        for (final srv in scanned) {
          _mergeServer(found, srv);
        }
      }

      final ordered = found.values.toList()
        ..sort((a, b) {
          // Prefer real Wi-Fi LAN servers over 127.0.0.1, then UDP hits, then more rooms.
          final aLoop = _isLoopbackUrl(a.baseUrl) ? 1 : 0;
          final bLoop = _isLoopbackUrl(b.baseUrl) ? 1 : 0;
          if (aLoop != bLoop) return aLoop.compareTo(bLoop);
          final aUdp = a.via == 'udp' ? 0 : 1;
          final bUdp = b.via == 'udp' ? 0 : 1;
          if (aUdp != bUdp) return aUdp.compareTo(bUdp);
          return b.roomCount.compareTo(a.roomCount);
        });
      return ordered;
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static void _mergeServer(
    Map<String, DiscoveredLanServer> map,
    DiscoveredLanServer next,
  ) {
    final existing = map[next.baseUrl];
    if (existing == null ||
        (existing.via != 'udp' && next.via == 'udp') ||
        next.rooms.length > existing.rooms.length) {
      map[next.baseUrl] = next;
    }
  }

  static bool _isLoopbackUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  static Future<List<String>> _localLanIpv4s() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      final ips = <String>{};
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('tun') ||
            name.contains('tap') ||
            name.contains('clash') ||
            name.contains('meta') ||
            name.contains('vpn') ||
            name.contains('utun') ||
            name.contains('rmnet') ||
            name.contains('ccmni')) {
          continue;
        }
        for (final addr in iface.addresses) {
          if (isPrivateLanIpv4(addr.address)) {
            ips.add(addr.address);
          }
        }
      }
      return ips.toList(growable: false);
    } on Object {
      return const [];
    }
  }

  static Future<List<DiscoveredLanServer>> _discoverViaUdp({
    required List<String> localIps,
    required int discoveryPort,
    required http.Client httpClient,
  }) async {
    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    Timer? hardTimeout;
    Timer? settleTimer;
    Timer? secondProbe;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final rng = Random();
      const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      final nonce = List.generate(
        12,
        (_) => chars[rng.nextInt(chars.length)],
      ).join();
      final probeBytes = utf8.encode(
        jsonEncode({'magic': kDiscoverMagic, 'nonce': nonce}),
      );
      final targets = extractBroadcastTargets(localIps);

      void sendProbes() {
        for (final target in targets) {
          try {
            socket?.send(probeBytes, InternetAddress(target), discoveryPort);
          } on Object {
            // Best-effort per broadcast target.
          }
        }
      }

      final rawReplies = <String, _UdpCandidate>{};
      final completer = Completer<void>();

      void finish() {
        if (!completer.isCompleted) completer.complete();
      }

      hardTimeout = Timer(const Duration(milliseconds: 1100), finish);
      secondProbe = Timer(const Duration(milliseconds: 300), sendProbes);

      sub = socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          Datagram? dg;
          while ((dg = socket?.receive()) != null) {
            final parsed = parseUdpReply(
              dg!.data,
              dg.address.address,
              nonce,
            );
            if (parsed == null) continue;
            for (final url in parsed.candidateUrls) {
              rawReplies.putIfAbsent(
                url,
                () => _UdpCandidate(
                  baseUrl: url,
                  serverName: parsed.serverName,
                  roomCount: parsed.roomCount,
                  rooms: parsed.rooms,
                ),
              );
            }
            // Give other LAN hosts a brief window, then finish quickly.
            settleTimer ??= Timer(const Duration(milliseconds: 260), finish);
          }
        },
        onError: (Object _) => finish(),
        onDone: finish,
      );

      sendProbes();
      await completer.future;

      if (rawReplies.isEmpty) return const [];

      final verified = await Future.wait(
        rawReplies.values.map(
          (cand) => _verifyCandidate(
            cand.baseUrl,
            httpClient: httpClient,
            via: 'udp',
            serverName: cand.serverName,
            roomsHint: cand.rooms,
            roomCountHint: cand.roomCount,
            timeout: const Duration(milliseconds: 1000),
          ),
        ),
      );
      return verified.whereType<DiscoveredLanServer>().toList();
    } on Object {
      return const [];
    } finally {
      hardTimeout?.cancel();
      settleTimer?.cancel();
      secondProbe?.cancel();
      await sub?.cancel();
      socket?.close();
    }
  }

  /// Parses and strictly validates a UDP discovery response packet.
  /// Exposed for unit testing.
  static ({
    List<String> candidateUrls,
    String serverName,
    int roomCount,
    List<String> rooms,
  })?
  parseUdpReply(List<int> data, String senderIp, String expectedNonce) {
    if (data.length > 4096 || expectedNonce.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['magic'] != kServerMagic) return null;
      final replyNonce = decoded['nonce'];
      if (replyNonce is! String || replyNonce != expectedNonce) {
        return null;
      }
      final port = decoded['port'];
      if (port is! int || port < 1 || port > 65535) {
        return null;
      }

      final urls = <String>{};
      final senderUrl = 'http://$senderIp:$port';
      if (isLanOrLocalUrl(senderUrl)) {
        urls.add(normalizeBaseUrl(senderUrl));
      }
      if (decoded['lan_urls'] is List) {
        for (final item in (decoded['lan_urls'] as List).whereType<String>()) {
          if (isLanOrLocalUrl(item)) {
            urls.add(normalizeBaseUrl(item));
          }
        }
      }
      if (urls.isEmpty) return null;

      final name = (decoded['server_name'] as String?)?.trim();
      final rooms = (decoded['rooms'] as List?)
              ?.whereType<String>()
              .map((c) => c.trim().toUpperCase())
              .where((c) => c.isNotEmpty)
              .toList() ??
          const <String>[];
      final roomCount = (decoded['room_count'] as int?) ?? rooms.length;
      return (
        candidateUrls: urls.toList(growable: false),
        serverName: (name != null && name.isNotEmpty) ? name : '局域网主机',
        roomCount: roomCount,
        rooms: rooms,
      );
    } on Object {
      return null;
    }
  }

  static Future<List<DiscoveredLanServer>> _probeKnownUrls({
    required List<String> knownUrls,
    required http.Client httpClient,
  }) async {
    final candidates = <String>{};
    for (final raw in knownUrls) {
      if (isLanOrLocalUrl(raw)) {
        candidates.add(normalizeBaseUrl(raw));
      }
    }
    candidates.add('http://127.0.0.1:$kDefaultHttpPort');

    final verified = await Future.wait(
      candidates.map(
        (url) => _verifyCandidate(
          url,
          httpClient: httpClient,
          via: 'cached',
          timeout: const Duration(milliseconds: 900),
        ),
      ),
    );
    return verified.whereType<DiscoveredLanServer>().toList();
  }

  static Future<List<DiscoveredLanServer>> _scanLanSubnets({
    required List<String> localIps,
    required int httpPort,
    required http.Client httpClient,
  }) async {
    final hostsToProbe = <String>[];
    final seenSubnets = <String>{};
    for (final selfIp in localIps) {
      final parts = selfIp.split('.');
      if (parts.length != 4) continue;
      final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
      if (!seenSubnets.add(prefix)) continue;
      for (int last = 1; last <= 254; last++) {
        final ip = '$prefix.$last';
        if (ip != selfIp) hostsToProbe.add(ip);
      }
      // Scan at most 2 subnets to keep latency crisp (< 2s).
      if (seenSubnets.length >= 2) break;
    }

    final verifiedServers = <DiscoveredLanServer>[];
    const batchSize = 64;
    for (int i = 0; i < hostsToProbe.length; i += batchSize) {
      final end = min(i + batchSize, hostsToProbe.length);
      final batch = hostsToProbe.sublist(i, end);
      final openIps = (await Future.wait(
        batch.map((ip) async {
          Socket? s;
          try {
            s = await Socket.connect(
              ip,
              httpPort,
              timeout: const Duration(milliseconds: 280),
            );
            return ip;
          } on Object {
            return null;
          } finally {
            s?.destroy();
          }
        }),
      )).whereType<String>().toList();

      if (openIps.isEmpty) continue;
      final batchVerified = await Future.wait(
        openIps.map(
          (ip) => _verifyCandidate(
            'http://$ip:$httpPort',
            httpClient: httpClient,
            via: 'lan_scan',
            timeout: const Duration(milliseconds: 1000),
          ),
        ),
      );
      verifiedServers.addAll(batchVerified.whereType<DiscoveredLanServer>());
      if (verifiedServers.length >= 4) break;
    }

    return verifiedServers;
  }

  static Future<http.Response?> _getNoRedirect(
    http.Client httpClient,
    Uri uri,
    Duration timeout,
  ) async {
    final req = http.Request('GET', uri)..followRedirects = false;
    final streamed = await httpClient.send(req).timeout(timeout);
    final resp = await http.Response.fromStream(streamed).timeout(timeout);
    if (resp.statusCode >= 300 && resp.statusCode < 400) return null;
    return resp;
  }

  static Future<DiscoveredLanServer?> _verifyCandidate(
    String baseUrl, {
    required http.Client httpClient,
    required String via,
    String? serverName,
    List<String>? roomsHint,
    int? roomCountHint,
    required Duration timeout,
  }) async {
    if (!isLanOrLocalUrl(baseUrl)) return null;
    try {
      final healthResp = await _getNoRedirect(
        httpClient,
        Uri.parse('$baseUrl/api/v1/health'),
        timeout,
      );
      if (healthResp == null || healthResp.statusCode != 200) return null;
      final healthJson = jsonDecode(utf8.decode(healthResp.bodyBytes));
      if (healthJson is! Map || healthJson['status'] != 'ok') return null;

      var rooms = roomsHint ?? const <String>[];
      var roomCount = roomCountHint ?? rooms.length;
      // Always fetch full room list if no hint or UDP truncated beyond 32 rooms.
      if (roomsHint == null || roomCount > rooms.length) {
        try {
          final roomsResp = await _getNoRedirect(
            httpClient,
            Uri.parse('$baseUrl/api/v1/rooms'),
            timeout,
          );
          if (roomsResp != null && roomsResp.statusCode == 200) {
            final parsed = jsonDecode(utf8.decode(roomsResp.bodyBytes));
            if (parsed is Map && parsed['items'] is List) {
              rooms = (parsed['items'] as List)
                  .whereType<Map>()
                  .map((r) => (r['room_code'] ?? '').toString().toUpperCase())
                  .where((c) => c.isNotEmpty)
                  .toList();
              roomCount = rooms.length;
            }
          }
        } on Object {
          // Health succeeded; room listing is optional.
        }
      }

      final host = Uri.parse(baseUrl).host;
      final fallbackName = _isLoopbackUrl(baseUrl) ? '本机直连' : '主机 $host';
      return DiscoveredLanServer(
        baseUrl: normalizeBaseUrl(baseUrl),
        serverName: (serverName != null && serverName.isNotEmpty)
            ? serverName
            : fallbackName,
        roomCount: roomCount,
        rooms: rooms,
        via: via,
      );
    } on Object {
      return null;
    }
  }
}

class _UdpCandidate {
  final String baseUrl;
  final String serverName;
  final int roomCount;
  final List<String> rooms;
  const _UdpCandidate({
    required this.baseUrl,
    required this.serverName,
    required this.roomCount,
    required this.rooms,
  });
}
