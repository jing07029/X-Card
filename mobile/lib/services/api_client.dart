import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/card_model.dart';
import '../models/profile_model.dart';
import '../models/room_model.dart';
import '../models/rule_model.dart';

typedef Json = Map<String, dynamic>;

class ApiException implements Exception {
  final String message;
  final int? status;
  final String? code;
  final List<dynamic> errors;
  const ApiException(
    this.message, {
    this.status,
    this.code,
    this.errors = const [],
  });
  bool get invalidSession =>
      const ['room_not_found', 'unauthorized', 'invalid_token'].contains(code);
  @override
  String toString() => message;
}

String normalizeBaseUrl(String raw) {
  final value = raw.trim();
  final origin = RegExp(
    r'^https?://(\[[0-9a-f:.]+\]|[a-z0-9.-]+)(?::([0-9]+))?/*$',
    caseSensitive: false,
  ).firstMatch(value);
  final uri = Uri.tryParse(value);
  if (origin == null ||
      uri == null ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535) {
    throw const FormatException('请输入有效的 HTTP 或 HTTPS 服务器地址');
  }
  final host = origin[1]!;
  if (!host.startsWith('[')) {
    final label = RegExp(
      r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
      caseSensitive: false,
    );
    final parts = host.split('.');
    if (host.length > 253 ||
        !parts.every(label.hasMatch) ||
        (RegExp(r'^[0-9.]+$').hasMatch(host) &&
            (parts.length != 4 ||
                parts.any((s) => (int.tryParse(s) ?? 256) > 255)))) {
      throw const FormatException('服务器主机名无效');
    }
  }
  return uri.origin;
}

String _id(String id) {
  if (id.isEmpty || id == '.' || id == '..') {
    throw const FormatException('无效的 ID');
  }
  return Uri.encodeComponent(id);
}

class XCardApiClient {
  final String baseUrl;
  final http.Client _client;
  final bool _ownsClient;
  XCardApiClient(String url, {http.Client? client})
    : baseUrl = normalizeBaseUrl(url),
      _client = client ?? http.Client(),
      _ownsClient = client == null;
  void close() {
    if (_ownsClient) _client.close();
  }

  Future<Json> _request(
    String path, {
    String method = 'GET',
    Json? body,
    String? token,
    Json? query,
    List<int>? bytes,
    String? filename,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1$path').replace(
      queryParameters: query == null
          ? null
          : {
              for (final e in query.entries)
                if (e.value != null && e.value != '') e.key: e.value.toString(),
            },
    );
    final http.BaseRequest request;
    if (bytes != null) {
      request = http.MultipartRequest(method, uri)
        ..files.add(
          http.MultipartFile.fromBytes('file', bytes, filename: filename),
        );
    } else {
      final message = http.Request(method, uri);
      if (body != null) {
        message.headers['Content-Type'] = 'application/json';
        message.bodyBytes = utf8.encode(jsonEncode(body));
      }
      request = message;
    }
    request.followRedirects = false;
    if (token != null && token.isNotEmpty) {
      request.headers['X-Profile-Token'] = token;
    }
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 30));
    final status = response.statusCode;
    Json data;
    try {
      final parsed = jsonDecode(utf8.decode(response.bodyBytes));
      if (parsed is! Json) throw const FormatException();
      data = parsed;
    } on FormatException {
      throw ApiException('服务器响应格式错误', status: status, code: 'invalid_response');
    }
    if (status < 200 || status >= 300) {
      throw ApiException(
        data['error'] ?? data['message'] ?? '请求失败',
        status: status,
        code: data['code'],
        errors: data['errors'] ?? const [],
      );
    }
    return data;
  }

  Future<Json> health() => _request('/health');
  Future<ServerInfo> serverInfo() async =>
      ServerInfo.fromJson(await _request('/server-info'));
  Future<List<T>> _list<T>(
    String path,
    T Function(Json) parse, [
    String key = 'items',
  ]) async =>
      ((await _request(path))[key] as List).cast<Json>().map(parse).toList();
  Future<List<CardKindMeta>> cardKinds() =>
      _list('/cards/kinds', CardKindMeta.fromJson, 'kinds');
  Future<List<CardFacePack>> listPacks() =>
      _list('/card-faces', CardFacePack.fromJson);
  Future<CardFacePack> getPack(String packId) async =>
      CardFacePack.fromJson(await _request('/card-faces/${_id(packId)}'));
  Future<CardFacePack> createPack(String name, String author) async =>
      CardFacePack.fromJson(
        await _request(
          '/card-faces',
          method: 'POST',
          body: {'name': name, 'author': author},
        ),
      );
  Future<Json> deletePack(String packId) =>
      _request('/card-faces/${_id(packId)}', method: 'DELETE');
  String _face(String packId, String kind) =>
      '/card-faces/${_id(packId)}/faces/${_id(kind)}';
  Future<CardFacePack> uploadFace(
    String packId,
    String kind,
    List<int> bytes,
    String filename,
  ) async => CardFacePack.fromJson(
    await _request(
      _face(packId, kind),
      method: 'POST',
      bytes: bytes,
      filename: filename,
    ),
  );
  Future<CardFacePack> deleteFace(String packId, String kind) async =>
      CardFacePack.fromJson(
        await _request(_face(packId, kind), method: 'DELETE'),
      );

  Future<Json> validateRule(Json ruleMap) =>
      _request('/rules/validate', method: 'POST', body: ruleMap);
  static const _rules = '/community/rules';
  Future<({List<CommunityRuleEntry> items, int total, int limit, int offset})>
  listCommunityRules({
    String? q,
    String? dealingMode,
    String? judgingMode,
    int? players,
    String? tag,
    String? sort,
    int? limit,
    int? offset,
    bool? officialOnly,
  }) async {
    final data = await _request(
      _rules,
      query: {
        'q': q,
        'dealing_mode': dealingMode,
        'judging_mode': judgingMode,
        'players': players,
        'tag': tag,
        'sort': sort,
        'limit': limit,
        'offset': offset,
        'official_only': officialOnly,
      },
    );
    final items = (data['items'] as List)
        .cast<Json>()
        .map(CommunityRuleEntry.fromJson)
        .toList();
    return (
      items: items,
      total: (data['total'] as int?) ?? items.length,
      limit: (data['limit'] as int?) ?? limit ?? 50,
      offset: (data['offset'] as int?) ?? offset ?? 0,
    );
  }

  Future<CommunityRuleEntry> getCommunityRule(String ruleId) async =>
      CommunityRuleEntry.fromJson(await _request('$_rules/${_id(ruleId)}'));
  Future<CommunityRuleEntry> publishRule(
    Json data, [
    String? profileToken,
  ]) async => CommunityRuleEntry.fromJson(
    await _request(
      _rules,
      method: 'POST',
      body: data,
      token: data['author_profile_id'] == null ? null : profileToken,
    ),
  );
  Future<Json> likeRule(String ruleId) =>
      _request('$_rules/${_id(ruleId)}/like', method: 'POST');
  Future<Json> downloadRule(String ruleId) =>
      _request('$_rules/${_id(ruleId)}/download', method: 'POST');

  Future<Json> createProfile(Json data) =>
      _request('/profiles', method: 'POST', body: data);
  Future<PlayerProfile> _profile(
    String id, {
    String method = 'GET',
    String? token,
    Json? body,
    List<int>? bytes,
    String? filename,
    bool avatar = false,
  }) async {
    final result = await _request(
      '/profiles/${_id(id)}${avatar ? '/avatar' : ''}',
      method: method,
      token: token,
      body: body,
      bytes: bytes,
      filename: filename,
    );
    return PlayerProfile.fromJson(result['profile']);
  }

  Future<PlayerProfile> getProfile(String profileId) => _profile(profileId);
  Future<PlayerProfile> updateProfile(
    String profileId,
    String token,
    Json data,
  ) => _profile(profileId, method: 'PUT', token: token, body: data);
  Future<PlayerProfile> uploadAvatar(
    String profileId,
    String token,
    List<int> bytes,
    String filename,
  ) => _profile(
    profileId,
    method: 'POST',
    token: token,
    avatar: true,
    bytes: bytes,
    filename: filename,
  );
  Future<PlayerProfile> deleteAvatar(String profileId, String token) =>
      _profile(profileId, method: 'DELETE', token: token, avatar: true);

  Future<List<RoomSummary>> listRooms() =>
      _list('/rooms', RoomSummary.fromJson);
  Future<RoomSummary> getRoom(String code) async =>
      RoomSummary.fromJson(await _request('/rooms/${_id(code)}'));
  Future<void> leaveRoom(String code, String playerId, String playerToken) async {
    await _request('/rooms/${_id(code)}/leave', method: 'POST', body: {
      'player_id': playerId,
      'player_token': playerToken,
    });
  }

  Future<Json> createRoom(Json data, [String? profileToken]) =>
      _enterRoom('/rooms', data, profileToken);

  Future<Json> joinRoom(String code, Json data, [String? profileToken]) =>
      _enterRoom('/rooms/${_id(code)}/join', data, profileToken);

  Future<Json> _enterRoom(String path, Json data, String? profileToken) async {
    Future<Json> submit(Json body) => _request(
      path,
      method: 'POST',
      body: body,
      token: body['profile_id'] == null ? null : profileToken,
    );
    try {
      return await submit(data);
    } on ApiException catch (e) {
      if (e.status != 404 || e.code != 'pack_not_found' ||
          (data['card_face_pack_id'] ?? 'base') == 'base') {
        rethrow;
      }
      return submit({...data, 'card_face_pack_id': 'base'});
    }
  }
}
