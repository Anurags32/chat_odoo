import 'dart:async';
import 'odoo_bus_service.dart';

/// WebSocket connection states for backward compatibility with chat
enum WsStatus { disconnected, connecting, connected, error }

/// Callback types
typedef OnMessageCallback = void Function(List<dynamic> messages);
typedef OnStatusCallback = void Function(WsStatus status);
typedef OnErrorCallback = void Function(String error);

/// Facade for WebSocketService backed by broadcast streams of OdooBusService
/// (safe for multiple simultaneous subscribers without callback clobbering).
class WebSocketService {
  final OdooBusService _bus = OdooBusService.instance;

  StreamSubscription? _statusSub;
  StreamSubscription? _rawSub;

  OnMessageCallback? onMessage;
  OnStatusCallback? onStatusChange;
  OnErrorCallback? onError;

  int _channelId = 0;

  WsStatus get status {
    switch (_bus.status) {
      case BusStatus.connected:
        return WsStatus.connected;
      case BusStatus.connecting:
        return WsStatus.connecting;
      case BusStatus.error:
        return WsStatus.error;
      case BusStatus.disconnected:
        return WsStatus.disconnected;
    }
  }

  WebSocketService() {
    _statusSub = _bus.statusStream.listen((_) {
      onStatusChange?.call(status);
    });

    _rawSub = _bus.rawMessagesStream.listen((msgs) {
      onMessage?.call(msgs);
    });
  }

  /// Connect and subscribe to a channel
  Future<void> connect({
    required int channelId,
    int lastMessageId = 0,
  }) async {
    _channelId = channelId;
    if (channelId > 0) {
      _bus.subscribeDiscussChannel(channelId);
    }
    await _bus.connect();
  }

  /// Unsubscribe only if needed (channels stay subscribed on shared bus for Chat List updates)
  Future<void> disconnect() async {
    _channelId = 0;
  }

  int get activeChannelId => _channelId;

  void dispose() {
    _statusSub?.cancel();
    _rawSub?.cancel();
  }
}
