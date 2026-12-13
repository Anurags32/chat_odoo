import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/websocket_service.dart';
import '../../../call/data/providers/call_provider.dart';

class WebSocketState {
  final WsStatus status;
  final int activeChannelId;
  final String? error;

  const WebSocketState({
    this.status = WsStatus.disconnected,
    this.activeChannelId = 0,
    this.error,
  });

  WebSocketState copyWith({
    WsStatus? status,
    int? activeChannelId,
    String? error,
  }) {
    return WebSocketState(
      status: status ?? this.status,
      activeChannelId: activeChannelId ?? this.activeChannelId,
      error: error,
    );
  }
}

/// Manages channel subscription and connection status for the active chat screen,
/// forwarding WebRTC bus events while leaving chat message state strictly to
/// [ChatNotifier] / [GroupMessagesNotifier] / [ConversationsMetaNotifier] to
/// prevent duplicate or cross-channel messages.
class WebSocketNotifier extends StateNotifier<WebSocketState> {
  final Ref? _ref;
  final WebSocketService _ws = WebSocketService();

  WebSocketNotifier([this._ref]) : super(const WebSocketState()) {
    _ws.onStatusChange = (s) {
      if (mounted) state = state.copyWith(status: s);
    };
    _ws.onError = (e) {
      if (mounted) state = state.copyWith(error: e);
    };
    _ws.onMessage = _handleLegacyCallEvents;
  }

  /// Connect and subscribe the shared Odoo Bus to [channelId].
  Future<void> connect({required int channelId, int lastMessageId = 0}) async {
    state = WebSocketState(status: _ws.status, activeChannelId: channelId);
    await _ws.connect(channelId: channelId, lastMessageId: lastMessageId);
    if (mounted) {
      state = state.copyWith(status: _ws.status);
    }
  }

  Future<void> disconnect() async {
    await _ws.disconnect();
    if (mounted) state = const WebSocketState();
  }

  void clearError() => state = state.copyWith(error: null);

  void _handleLegacyCallEvents(List<dynamic> events) {
    final ref = _ref;
    if (ref == null) return;
    for (final event in events) {
      try {
        if (event is! Map) continue;
        final message = event['message'];
        if (message is! Map) continue;
        final type = message['type'] as String?;
        if (type == 'webrtc_call') {
          final payload = message['payload'];
          if (payload is Map) {
            final map = payload.cast<String, dynamic>();
            final eventName = map['event'] as String? ?? '';
            ref.read(callManagerProvider.notifier).handleBusEvent(eventName, map);
          }
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[WS] Call event error: $e');
      }
    }
  }

  @override
  void dispose() {
    _ws.dispose();
    super.dispose();
  }
}

final webSocketProvider =
    StateNotifierProvider.autoDispose<WebSocketNotifier, WebSocketState>(
  (ref) => WebSocketNotifier(ref),
);
