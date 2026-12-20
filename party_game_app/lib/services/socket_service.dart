import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../core/storage/local_storage.dart';
import 'api_service.dart';

enum SocketStatus {
  disconnected,
  connecting,
  connected,
  reconnecting,
}

class _QueuedSocketMessage {
  final Map<String, dynamic> payload;
  final DateTime enqueuedAt;
  const _QueuedSocketMessage(this.payload, this.enqueuedAt);
}

/// 真实 WebSocket 长连接即时通信服务
/// 支持实时聊天、向对手扔道具物理广播、房间席位变动同步
class SocketService {
  static final SocketService _instance = SocketService._internal();
  factory SocketService() => _instance;
  SocketService._internal();

  static const String envWsUrl = String.fromEnvironment('WS_BASE_URL', defaultValue: '');
  static const int _maxPendingQueueSize = 40;
  static const Duration _pendingMessageTtl = Duration(seconds: 15);
  static const List<int> _reconnectBackoffSeconds = [3, 6, 12, 30];

  static const List<String> _prodWsUrls = [
    'wss://fwpt.cn/party-game/ws',
    'wss://fwpt.cn/ws',
  ];

  static const List<String> _debugWsUrls = [
    'wss://fwpt.cn/party-game/ws',
    'wss://fwpt.cn/ws',
    'ws://127.0.0.1:9001/ws',
  ];

  static List<String> get wsUrls => kDebugMode ? _debugWsUrls : _prodWsUrls;

  List<String> _resolveWsUrls() {
    final resolved = <String>[];
    final override = envWsUrl.trim();
    if (override.isNotEmpty) {
      resolved.add(override);
    }
    final activeHttp = ApiService().activeBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (activeHttp.startsWith('https://')) {
      resolved.add('wss://${activeHttp.substring(8)}/ws');
    } else if (kDebugMode && activeHttp.startsWith('http://')) {
      resolved.add('ws://${activeHttp.substring(7)}/ws');
    }
    for (final fallback in wsUrls) {
      if (!resolved.contains(fallback)) {
        resolved.add(fallback);
      }
    }
    return resolved;
  }

  WebSocket? _socket;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  bool _isConnecting = false;
  bool _isPaused = false;
  int _reconnectAttempts = 0;

  final ValueNotifier<SocketStatus> statusNotifier =
      ValueNotifier<SocketStatus>(SocketStatus.disconnected);
  SocketStatus get status => statusNotifier.value;

  final _messageController = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get messageStream => _messageController.stream;

  String? _currentUserId;
  String? _currentNickname;
  Map<String, dynamic>? _lastJoinRoomMsg;
  final List<_QueuedSocketMessage> _pendingQueue = [];

  bool get isConnected => _socket != null && _socket!.readyState == WebSocket.open;

  void _setStatus(SocketStatus next) {
    if (statusNotifier.value != next) {
      statusNotifier.value = next;
    }
  }

  bool _isNonQueueableMessage(Map<String, dynamic> msg) {
    final type = msg['type']?.toString() ?? '';
    return type == 'PING' || type == 'HEARTBEAT_PONG' || type == 'GAME_ACTION';
  }

  void _enqueuePending(Map<String, dynamic> msg) {
    if (_isNonQueueableMessage(msg)) return;
    _pruneExpiredPending();
    if (_pendingQueue.length >= _maxPendingQueueSize) {
      _pendingQueue.removeAt(0);
    }
    _pendingQueue.add(_QueuedSocketMessage(msg, DateTime.now()));
  }

  void _pruneExpiredPending() {
    final now = DateTime.now();
    _pendingQueue.removeWhere(
      (item) => now.difference(item.enqueuedAt) > _pendingMessageTtl,
    );
  }

  void initUser({required String userId, String? nickname}) {
    _currentUserId = userId;
    _currentNickname = nickname;
    if (isConnected) {
      send({
        'type': 'INIT_USER',
        'userId': userId,
        'nickname': nickname ?? '玩家',
        'token': LocalStorage.getAuthToken() ?? '',
      });
    } else if (!_isPaused) {
      connect(userId: userId, nickname: nickname);
    }
  }

  /// 应用退入后台时暂停心跳和重连定时器，避免后台无意义耗电
  void onAppPaused() {
    _isPaused = true;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  /// 应用恢复前台时恢复心跳或立即触发重连
  void onAppResumed({String? userId, String? nickname}) {
    _isPaused = false;
    if (userId != null) {
      _currentUserId = userId;
      _currentNickname = nickname;
    }
    if (isConnected) {
      _setStatus(SocketStatus.connected);
      _startHeartbeat();
      _flushPendingMessages();
    } else {
      _reconnectAttempts = 0;
      connect(userId: _currentUserId, nickname: _currentNickname);
    }
  }

  Future<void> connect({String? userId, String? nickname}) async {
    if (userId != null) {
      _currentUserId = userId;
      _currentNickname = nickname;
    }

    if (_isPaused) return;

    if (isConnected) {
      _setStatus(SocketStatus.connected);
      if (userId != null) {
        send({
          'type': 'INIT_USER',
          'userId': userId,
          'nickname': nickname ?? '玩家',
          'token': LocalStorage.getAuthToken() ?? '',
        });
      }
      _flushPendingMessages();
      return;
    }

    if (_isConnecting) return;
    _isConnecting = true;
    _setStatus(_reconnectAttempts > 0 ? SocketStatus.reconnecting : SocketStatus.connecting);

    for (final urlStr in _resolveWsUrls()) {
      if (_isPaused) {
        _isConnecting = false;
        return;
      }
      try {
        debugPrint('正在尝试建立 WebSocket 长连接: $urlStr');
        final socket = await WebSocket.connect(urlStr).timeout(const Duration(seconds: 4));
        if (_isPaused) {
          await socket.close();
          _isConnecting = false;
          return;
        }
        _socket = socket;
        _isConnecting = false;
        _reconnectAttempts = 0;
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        _setStatus(SocketStatus.connected);
        debugPrint('🎉 WebSocket 连接成功: $urlStr');

        _startHeartbeat();

        // 注册当前用户信息
        final uid = userId ?? _currentUserId;
        final nick = nickname ?? _currentNickname;
        if (uid != null) {
          send({
            'type': 'INIT_USER',
            'userId': uid,
            'nickname': nick ?? '玩家',
            'token': LocalStorage.getAuthToken() ?? '',
          });
        }

        // 若之前在房间中，重新连上后自动重新加入房间绑定席位
        if (_lastJoinRoomMsg != null) {
          try {
            _socket!.add(jsonEncode(_lastJoinRoomMsg));
          } catch (_) {}
        }

        // 冲刷发送队列中未过期的消息
        _flushPendingMessages();

        socket.listen(
          (data) {
            try {
              final raw = jsonDecode(data.toString());
              if (raw is Map) {
                final map = Map<String, dynamic>.from(raw);
                if (map['type'] == 'HEARTBEAT_PING') {
                  send({
                    'type': 'HEARTBEAT_PONG',
                    'userId': _currentUserId,
                    'timestamp': DateTime.now().millisecondsSinceEpoch,
                  });
                  return;
                }
                _messageController.add(map);
              }
            } catch (e) {
              debugPrint('Socket JSON解析错误: $e');
            }
          },
          onDone: () => _onDisconnected(),
          onError: (e) => _onDisconnected(),
        );
        return;
      } catch (e) {
        debugPrint('尝试 $urlStr 失败: $e');
      }
    }

    _isConnecting = false;
    _scheduleReconnect();
  }

  void send(Map<String, dynamic> msg) {
    if (msg['type'] == 'JOIN_ROOM') {
      _lastJoinRoomMsg = msg;
    } else if (msg['type'] == 'LEAVE_ROOM') {
      _lastJoinRoomMsg = null;
    }

    if (isConnected) {
      try {
        _socket!.add(jsonEncode(msg));
      } catch (_) {
        _enqueuePending(msg);
      }
    } else {
      _enqueuePending(msg);
      if (!_isPaused) {
        connect(userId: _currentUserId, nickname: _currentNickname);
      }
    }
  }

  void _flushPendingMessages() {
    _pruneExpiredPending();
    while (_pendingQueue.isNotEmpty && isConnected) {
      final entry = _pendingQueue.removeAt(0);
      try {
        _socket!.add(jsonEncode(entry.payload));
      } catch (_) {
        _pendingQueue.insert(0, entry);
        break;
      }
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    if (_isPaused) return;
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (t) {
      if (_isPaused) {
        t.cancel();
        return;
      }
      if (isConnected) {
        send({'type': 'PING'});
      }
    });
  }

  void _onDisconnected() {
    _socket = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    if (_isPaused) {
      _setStatus(SocketStatus.disconnected);
      return;
    }
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_isPaused) {
      _setStatus(SocketStatus.disconnected);
      return;
    }
    _reconnectTimer?.cancel();
    final idx = _reconnectAttempts.clamp(0, _reconnectBackoffSeconds.length - 1);
    final delaySec = _reconnectBackoffSeconds[idx];
    _reconnectAttempts += 1;
    _setStatus(SocketStatus.reconnecting);
    debugPrint('WebSocket 将在 ${delaySec}s 后执行第 $_reconnectAttempts 次退避重连');
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      connect(userId: _currentUserId, nickname: _currentNickname);
    });
  }

  void dispose() {
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _socket?.close();
    _setStatus(SocketStatus.disconnected);
  }
}
