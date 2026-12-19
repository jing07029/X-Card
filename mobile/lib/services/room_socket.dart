import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/room_model.dart';
import 'api_client.dart';

typedef SocketConnector = WebSocketChannel Function(Uri uri);

class RoomSocketConnection {
  final Uri uri;
  final SocketConnector? connector;
  final HttpClient Function() clientFactory;
  HttpClient? _upgrade;
  final Future<Json> Function() rejoinCallback;
  final void Function(Json) onMessage;
  final void Function(String)? onStatus;
  final void Function(ApiException)? onRejected;
  RoomSocketConnection({
    required String baseUrl,
    required SavedSession session,
    required this.rejoinCallback,
    required this.onMessage,
    this.onStatus,
    this.onRejected,
    this.connector,
    this.clientFactory = HttpClient.new,
  }) : uri = _uri(baseUrl, session);
  static Uri _uri(String baseUrl, SavedSession s) {
    final base = Uri.parse(normalizeBaseUrl(baseUrl));
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      pathSegments: ['ws', 'rooms', s.roomCode],
      queryParameters: {'player_id': s.playerId, 'token': s.playerToken},
    );
  }

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeat, _timeout, _retry;
  bool _stopped = false, _open = false, _connecting = false;
  int _delay = 1;

  Future<void> connect() async {
    if (_stopped || _connecting || _channel != null) return;
    _retry?.cancel();
    _connecting = true;
    onStatus?.call('connecting');
    await _openChannel();
  }

  WebSocketChannel _connect(Uri uri) {
    final client = _upgrade = clientFactory();
    return IOWebSocketChannel.connect(uri, customClient: client);
  }

  Future<void> _openChannel() async {
    if (_stopped) return;
    try {
      final ws = _channel = (connector ?? _connect)(uri);
      _subscription = ws.stream.listen(
        (raw) {
          if (_channel != ws) return;
          try {
            final message = jsonDecode(raw) as Json;
            if (message['type'] == 'pong') _delay = 1;
            _armTimeout();
            onMessage(message);
          } on Object {
            onMessage({
              'type': 'error',
              'code': 'protocol_error',
              'message': '无法读取服务器消息',
            });
          }
        },
        onError: (Object error) => _closed(ws),
        onDone: () => _closed(ws),
      );
      try {
        _timeout = Timer(const Duration(seconds: 20), _schedule);
        await ws.ready;
      } on Object {
        _closed(ws);
        return;
      }
      if (_stopped || _channel != ws) return;
      _open = true;
      _connecting = false;
      _upgrade?.close();
      _upgrade = null;
      _armTimeout();
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
        try {
          send('ping');
        } on Object {
          _closed(ws);
        }
      });
      onStatus?.call('connected');
    } on Object {
      _schedule();
    }
  }

  void _armTimeout() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 65), _schedule);
  }

  void _closed(WebSocketChannel ws) {
    if (_stopped || _channel != ws) return;
    final code = ws.closeCode;
    if ([4401, 4403, 4404].contains(code)) {
      _reject(
        ApiException(
          '房间已关闭或会话已失效，请重新加入',
          code: code == 4404 ? 'room_not_found' : 'unauthorized',
        ),
      );
    } else if (code == 1000 || code == 4409) {
      dispose();
      onStatus?.call('disconnected');
    } else {
      _schedule();
    }
  }

  void _reject(ApiException error) {
    dispose();
    onStatus?.call('rejected');
    onRejected?.call(error);
  }

  void _schedule() {
    if (_stopped) return;
    _detach();
    _connecting = true;
    _retry = Timer(Duration(seconds: _delay), _rejoin);
    _delay = (_delay * 2).clamp(1, 30);
    onStatus?.call('reconnecting');
  }

  Future<void> _rejoin() async {
    try {
      final result = await rejoinCallback();
      if (_stopped) return;
      onMessage({'type': 'room_state', 'state': result['room']});
      await _openChannel();
    } on Object catch (e) {
      if (_stopped) return;
      if (e is ApiException && e.invalidSession) {
        _reject(e);
      } else {
        _schedule();
      }
    }
  }

  void send(String type, [Json data = const {}]) {
    if (!_open || _stopped) throw StateError('连接尚未恢复，请稍候再操作');
    _channel!.sink.add(jsonEncode({...data, 'type': type}));
  }

  void leave() {
    try {
      if (_open) send('leave_room');
    } on Object {
      /* Already closed. */
    } finally {
      dispose();
    }
  }

  void _detach() {
    _open = false;
    _upgrade?.close(force: true);
    _upgrade = null;
    _heartbeat?.cancel();
    _timeout?.cancel();
    _retry?.cancel();
    final ws = _channel;
    _channel = null;
    try {
      _subscription?.cancel().ignore();
    } on Object {
      /* Already detached. */
    }
    _subscription = null;
    try {
      ws?.sink.close(1000).ignore();
    } on Object {
      /* Transport lost. */
    }
  }

  void dispose() {
    _stopped = true;
    _detach();
  }
}
