import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import '../../features/chat/domain/models/channel_model.dart';
import '../storage/storage_service.dart';
import 'api_constants.dart';

/// Connection statuses for the unified Odoo Bus
enum BusStatus { disconnected, connecting, connected, error }

/// Parsed peer notification received over the bus (WebRTC)
class OdooPeerNotification {
  final int senderSessionId;
  final String event; // offer, answer, ice-candidate, trackChange, disconnect
  final int channelId;
  final Map<String, dynamic> payload;
  final int sequence;

  OdooPeerNotification({
    required this.senderSessionId,
    required this.event,
    required this.channelId,
    required this.payload,
    required this.sequence,
  });

  @override
  String toString() =>
      'OdooPeerNotification(sender: $senderSessionId, event: $event, channel: $channelId, seq: $sequence)';
}

/// Real-time incoming chat message parsed from Odoo 17/18 Bus
class OdooBusMessageEvent {
  final int channelId;
  final ChatMessageModel message;

  const OdooBusMessageEvent({
    required this.channelId,
    required this.message,
  });
}

/// Real-time typing status update from Odoo Bus
class OdooTypingEvent {
  final int channelId;
  final int partnerId;
  final String partnerName;
  final bool isTyping;

  const OdooTypingEvent({
    required this.channelId,
    required this.partnerId,
    required this.partnerName,
    required this.isTyping,
  });
}

/// Real-time emoji reaction update from Odoo Bus / WebSocket.
class OdooReactionEvent {
  final int messageId;
  final int? channelId;
  final String emoji;
  final int? partnerId;
  final String? partnerName;
  final List<int> partnerIds;
  final List<String> partnerNames;
  final int? count;
  final bool isRemove;

  const OdooReactionEvent({
    required this.messageId,
    this.channelId,
    required this.emoji,
    this.partnerId,
    this.partnerName,
    this.partnerIds = const [],
    this.partnerNames = const [],
    this.count,
    this.isRemove = false,
  });
}

/// Real-time seen / fetched read-receipt update from Odoo Bus
class OdooReadReceiptEvent {
  final int channelId;
  final int partnerId;
  final int? seenMessageId;
  final int? fetchedMessageId;

  const OdooReadReceiptEvent({
    required this.channelId,
    required this.partnerId,
    this.seenMessageId,
    this.fetchedMessageId,
  });
}

/// Real-time message edit, deletion, pin, or star update from Odoo Bus
class OdooMessageUpdateEvent {
  final int messageId;
  final int? channelId;
  final String? newBody;
  final bool? isDeleted;
  final bool? isPinned;
  final bool? isStarred;

  const OdooMessageUpdateEvent({
    required this.messageId,
    this.channelId,
    this.newBody,
    this.isDeleted,
    this.isPinned,
    this.isStarred,
  });
}

/// Real-time online/away/offline presence update from Odoo Bus
class OdooPresenceEvent {
  final int partnerId;
  final String imStatus;

  const OdooPresenceEvent({
    required this.partnerId,
    required this.imStatus,
  });
}

/// Unified Odoo WebSocket Bus Service (SINGLE shared connection for Chat, Presence, and RTC Calls)
class OdooBusService {
  static final OdooBusService instance = OdooBusService._internal();

  OdooBusService._internal();

  WebSocket? _socket;
  StreamSubscription? _subscription;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _keepAliveTimer;
  Timer? _reconnectTimer;

  BusStatus _status = BusStatus.disconnected;
  BusStatus get status => _status;

  final Set<String> _channels = <String>{};
  int _lastNotificationId = 0;
  bool _isDisposed = false;
  int _reconnectAttempts = 0;

  @visibleForTesting
  bool skipSocketConnect = false;

  // Broadcast streams (never overwrite single callbacks across subscribers)
  final _rawMessagesController = StreamController<List<dynamic>>.broadcast();
  Stream<List<dynamic>> get rawMessagesStream => _rawMessagesController.stream;

  final _busEventsController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get busEvents => _busEventsController.stream;

  final _chatMessageController =
      StreamController<OdooBusMessageEvent>.broadcast();
  Stream<OdooBusMessageEvent> get incomingMessages =>
      _chatMessageController.stream;

  final _typingController = StreamController<OdooTypingEvent>.broadcast();
  Stream<OdooTypingEvent> get typingEvents => _typingController.stream;

  final _reactionController = StreamController<OdooReactionEvent>.broadcast();
  Stream<OdooReactionEvent> get reactionEvents => _reactionController.stream;

  final _readReceiptController =
      StreamController<OdooReadReceiptEvent>.broadcast();
  Stream<OdooReadReceiptEvent> get readReceiptEvents =>
      _readReceiptController.stream;

  final _messageUpdateController =
      StreamController<OdooMessageUpdateEvent>.broadcast();
  Stream<OdooMessageUpdateEvent> get messageUpdateEvents =>
      _messageUpdateController.stream;

  final _presenceController = StreamController<OdooPresenceEvent>.broadcast();
  Stream<OdooPresenceEvent> get presenceEvents => _presenceController.stream;

  final _reconnectedController = StreamController<void>.broadcast();
  Stream<void> get onReconnected => _reconnectedController.stream;

  // WebRTC streams (preserved 100% compatible)
  final _peerNotificationController =
      StreamController<OdooPeerNotification>.broadcast();
  Stream<OdooPeerNotification> get peerNotifications =>
      _peerNotificationController.stream;

  final _sessionEndedController = StreamController<int>.broadcast();
  Stream<int> get sessionEnded => _sessionEndedController.stream;

  final _rtcSessionsUpdateController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get rtcSessionsUpdate =>
      _rtcSessionsUpdateController.stream;

  final _statusController = StreamController<BusStatus>.broadcast();
  Stream<BusStatus> get statusStream => _statusController.stream;

  // Legacy callback hooks kept for backward compatibility
  void Function(BusStatus)? onStatusChange;
  void Function(List<dynamic>)? onRawMessages;

  /// Add a channel to the bus subscription (e.g. 'discuss.channel_1')
  void addChannel(String channel) {
    if (channel.isEmpty) return;
    if (_channels.add(channel)) {
      if (kDebugMode) {
        debugPrint(
          '[BUS] Added channel: $channel (total: ${_channels.length})',
        );
      }
      if (_status == BusStatus.connected) {
        _sendSubscribeFrame();
      } else if (_status == BusStatus.disconnected && !_isDisposed) {
        connect();
      }
    }
  }

  /// Subscribe to a Discuss channel ID across Odoo 17/18 channel naming conventions
  void subscribeDiscussChannel(int channelId) {
    if (channelId <= 0) return;
    final added1 = _channels.add('discuss.channel_$channelId');
    final added2 = _channels.add('channel_$channelId');
    if ((added1 || added2) && _status == BusStatus.connected) {
      _sendSubscribeFrame();
    } else if (_status == BusStatus.disconnected && !_isDisposed) {
      connect();
    }
  }

  /// Remove a channel from subscription
  void removeChannel(String channel) {
    if (_channels.remove(channel)) {
      if (_status == BusStatus.connected && _channels.isNotEmpty) {
        _sendSubscribeFrame();
      }
    }
  }

  /// Explicitly add multiple channels
  void setChannels(Iterable<String> channels) {
    bool changed = false;
    for (final c in channels) {
      if (c.isNotEmpty && _channels.add(c)) {
        changed = true;
      }
    }
    if (changed && _status == BusStatus.connected) {
      _sendSubscribeFrame();
    } else if (_status == BusStatus.disconnected && !_isDisposed) {
      connect();
    }
  }

  /// Send standard Odoo 18 presence update frame over WebSocket.
  void sendPresenceUpdate({
    int inactivityPeriodMs = 0,
    List<int>? trackedPartnerIds,
  }) {
    if (_socket == null || _status != BusStatus.connected) return;
    final frame = {
      'event_name': 'update_presence',
      'data': {
        'inactivity_period': inactivityPeriodMs,
        'im_status_ids_by_model': {
          if (trackedPartnerIds != null && trackedPartnerIds.isNotEmpty)
            'res.partner': trackedPartnerIds,
        },
      },
    };
    try {
      _socket?.add(jsonEncode(frame));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[BUS] sendPresenceUpdate error: $e');
      }
    }
  }

  void _ensureConnectivityListener() {
    if (_connectivitySub != null) return;
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
        final hasNet = results.any(
          (r) =>
              r == ConnectivityResult.mobile ||
              r == ConnectivityResult.wifi ||
              r == ConnectivityResult.ethernet ||
              r == ConnectivityResult.vpn,
        );
        if (hasNet && !_isDisposed && _status != BusStatus.connected) {
          _reconnectTimer?.cancel();
          _reconnectAttempts = 0;
          connect();
        } else if (!hasNet && _status == BusStatus.connected) {
          _setStatus(BusStatus.disconnected);
        }
      });
    } catch (_) {}
  }

  /// Connect to Odoo WebSocket bus
  Future<void> connect() async {
    if (skipSocketConnect) return;
    if (_status == BusStatus.connecting || _status == BusStatus.connected) {
      return;
    }

    _isDisposed = false;
    _ensureConnectivityListener();
    final wasReconnecting = _reconnectAttempts > 0;
    _setStatus(BusStatus.connecting);

    try {
      final sessionCookie = await StorageService.instance.getSessionCookie();
      final partnerId = await StorageService.instance.getPartnerId();

      if (partnerId != null && partnerId > 0) {
        _channels.add('res.partner_$partnerId');
        _channels.add('partner_$partnerId');
      }

      final wsEndpoint = ApiConstants.wsUrl;
      final origin = ApiConstants.wsOrigin;

      if (kDebugMode) {
        debugPrint(
          '[BUS] Connecting: $wsEndpoint (session: ${sessionCookie != null ? "present" : "missing"})',
        );
      }

      final headers = <String, dynamic>{
        'Origin': origin,
        'ngrok-skip-browser-warning': 'true',
      };

      if (sessionCookie != null && sessionCookie.isNotEmpty) {
        headers['Cookie'] = 'session_id=$sessionCookie';
      }

      _socket = await WebSocket.connect(
        wsEndpoint,
        headers: headers,
      ).timeout(const Duration(seconds: 12));

      _reconnectAttempts = 0;
      _setStatus(BusStatus.connected);
      if (kDebugMode) {
        debugPrint('[BUS] WebSocket Connected.');
      }

      _sendSubscribeFrame();
      sendPresenceUpdate(inactivityPeriodMs: 0);

      if (wasReconnecting) {
        _reconnectedController.add(null);
      }

      _subscription = _socket!.listen(
        _onDataReceived,
        onError: _handleError,
        onDone: _handleDone,
        cancelOnError: false,
      );

      // Keepalive byte 0x00 every 50 seconds (Odoo websocket_worker standard)
      _keepAliveTimer?.cancel();
      _keepAliveTimer = Timer.periodic(const Duration(seconds: 50), (_) {
        try {
          _socket?.add(Uint8List.fromList([0]));
        } catch (e) {
          if (kDebugMode) debugPrint('[BUS] Keepalive failed: $e');
        }
      });
    } catch (e) {
      if (kDebugMode) debugPrint('[BUS] Connection failed: $e');
      _setStatus(BusStatus.error);
      _scheduleReconnect();
    }
  }

  void _sendSubscribeFrame() {
    if (_socket == null || _status != BusStatus.connected) return;

    final subscribeMsg = {
      'event_name': 'subscribe',
      'data': {
        'channels': _channels.toList(),
        'last': _lastNotificationId,
      },
    };

    try {
      _socket?.add(jsonEncode(subscribeMsg));
    } catch (e) {
      if (kDebugMode) debugPrint('[BUS] Error sending subscribe frame: $e');
    }
  }

  void _onDataReceived(dynamic raw) {
    if (raw is! String) return;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        processRawFrames(decoded);
      } else if (decoded is Map) {
        processRawFrames([decoded]);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[BUS] Failed to decode bus frame: $e');
    }
  }

  /// Public for deterministic unit testing of Odoo 17/18 bus frame parsing.
  @visibleForTesting
  void processRawFrames(List<dynamic> frames) {
    _rawMessagesController.add(frames);
    onRawMessages?.call(frames);
    for (final item in frames) {
      if (item is Map) {
        final map = item.cast<String, dynamic>();
        final nid = map['id'];
        if (nid is int && nid > _lastNotificationId) {
          _lastNotificationId = nid;
        }
        _processBusFrame(map);
      }
    }
  }

  void _processBusFrame(Map<String, dynamic> frame) {
    _busEventsController.add(frame);

    dynamic message = frame['message'] ?? frame;
    if (message is String) {
      try {
        message = jsonDecode(message);
      } catch (_) {}
    }

    if (message is! Map) return;
    final map = message.cast<String, dynamic>();
    final type = map['type'] as String? ?? '';
    final payload = map['payload'];

    if (kDebugMode && type.isNotEmpty) {
      debugPrint('[BUS] Frame type=$type');
    }

    // 1. WebRTC Peer Notification
    if (type == 'discuss.channel.rtc.session/peer_notification') {
      if (payload is Map) {
        final sender = payload['sender'] as int?;
        final notifications = payload['notifications'] as List?;
        if (sender != null && notifications != null) {
          for (final notif in notifications) {
            _dispatchPeerNotification(sender, notif);
          }
        }
      }
      return;
    }

    // 2. WebRTC Active Sessions Update
    if (type == 'discuss.channel/rtc_sessions_update' ||
        type == 'mail.channel/rtc_sessions_update') {
      if (payload is Map) {
        _rtcSessionsUpdateController.add(payload.cast<String, dynamic>());
      }
      return;
    }

    // 3. WebRTC Session Ended
    if (type == 'discuss.channel.rtc.session/ended') {
      if (payload is Map) {
        final sessionId = payload['sessionId'] as int?;
        if (sessionId != null) {
          _sessionEndedController.add(sessionId);
        }
      }
      return;
    }

    // 4. New Chat Message (Odoo 17 & 18)
    if (type == 'discuss.channel/new_message' ||
        type == 'mail.channel/new_message') {
      if (payload is Map) {
        _handleNewMessagePayload(payload.cast<String, dynamic>());
      }
      return;
    }

    // 5. Odoo 18 Unified Store Insert (`mail.record/insert` or `mail.message/insert`)
    if (type == 'mail.record/insert' || type == 'mail.message/insert') {
      if (payload is Map) {
        _handleRecordInsertPayload(payload.cast<String, dynamic>());
      }
      return;
    }

    // 6. Typing Indicator
    if (type == 'discuss.channel.member/typing_status' ||
        type == 'mail.channel.member/typing_status' ||
        type.contains('typing')) {
      if (payload is Map) {
        _handleTypingPayload(payload.cast<String, dynamic>());
      }
      return;
    }

    // 7. Read Receipts (Seen / Fetched)
    if (type == 'discuss.channel.member/seen' ||
        type == 'discuss.channel.member/fetched' ||
        type == 'mail.channel.member/seen' ||
        type == 'mail.channel.member/fetched') {
      if (payload is Map) {
        _handleReadReceiptPayload(payload.cast<String, dynamic>());
      }
      return;
    }

    // 8. Message Reactions (custom `message_reaction` + standard Odoo Discuss events)
    if (type == 'message_reaction' ||
        type == 'mail.message/reaction' ||
        type == 'mail.message/toggle_reaction') {
      if (payload is Map) {
        _handleReactionPayload(payload.cast<String, dynamic>());
      } else {
        // Support flat WebSocket envelopes where fields sit directly at top level:
        // { "type": "message_reaction", "message_id": 125, "channel_id": 3, "partner_id": 7, "content": "👍", "action": "add" }
        _handleReactionPayload(map);
      }
      return;
    }

    // 8b. Custom `chat_message` bus frames that wrap reaction events
    if (type == 'chat_message' && payload is Map) {
      final chatPayload = payload.cast<String, dynamic>();
      final innerType =
          (chatPayload['type'] ?? chatPayload['event'] ?? '')
              .toString()
              .toLowerCase();
      if (innerType == 'message_reaction' ||
          innerType == 'reaction' ||
          (chatPayload.containsKey('message_id') &&
              (chatPayload.containsKey('content') ||
                  chatPayload.containsKey('emoji')) &&
              chatPayload.containsKey('action'))) {
        _handleReactionPayload(chatPayload);
        return;
      }
    }

    // 9. Message Delete / Update
    if (type == 'mail.message/delete' || type == 'mail.record/delete') {
      if (payload is Map) {
        _handleDeletePayload(payload.cast<String, dynamic>());
      }
      return;
    }

    // 10. Presence (`bus.bus/im_status_updated`)
    if (type == 'bus.bus/im_status_updated' ||
        type == 'res.partner/im_status') {
      if (payload is Map) {
        _handlePresencePayload(payload.cast<String, dynamic>());
      }
    }
  }

  void _handleNewMessagePayload(Map<String, dynamic> payload) {
    final fallbackChannelId = _parseInt(payload['id'] ?? payload['channel_id']);
    final data = payload['data'] is Map
        ? (payload['data'] as Map).cast<String, dynamic>()
        : payload;

    // Build lookup tables for Odoo 18 normalized Store records
    final partnersById = _indexById(data['res.partner']);
    final attachmentsById = _indexById(data['ir.attachment']);

    final rawMessages = data['mail.message'] ??
        (data['message'] is Map ? [data['message']] : null);

    if (rawMessages is List) {
      final messagesById = _indexById(rawMessages);
      // In Odoo 18 `discuss.channel/new_message`, `data["mail.message"]` often
      // includes BOTH the new reply message AND the older parent message it
      // quotes. Track referenced parent IDs so we attach parent info to the
      // reply instead of emitting the old parent as a duplicate new message.
      final explicitNewId = _parseInt(payload['message_id']);
      final referencedParentIds = <int>{};
      for (final raw in rawMessages) {
        if (raw is! Map) continue;
        final rawParent =
            raw['parentMessage'] ?? raw['parent_message'] ?? raw['parent_id'];
        final pid = rawParent is Map
            ? _parseInt(rawParent['id'])
            : (rawParent is List && rawParent.isNotEmpty
                  ? _parseInt(rawParent.first)
                  : _parseInt(rawParent));
        if (pid > 0) referencedParentIds.add(pid);
      }

      for (final raw in rawMessages) {
        if (raw is! Map) continue;
        final msgMap = raw.cast<String, dynamic>();
        final msgId = _parseInt(msgMap['id']);
        if (msgId <= 0) continue;

        // Skip Store helper parent records when an explicit new message exists
        if (referencedParentIds.contains(msgId) &&
            msgId != explicitNewId &&
            rawMessages.length > 1) {
          continue;
        }

        final msg = _parseStoreMessage(
          msgMap,
          fallbackChannelId: fallbackChannelId,
          partnersById: partnersById,
          attachmentsById: attachmentsById,
          messagesById: messagesById,
        );
        if (msg != null && (msg.channelId ?? fallbackChannelId) > 0) {
          _chatMessageController.add(
            OdooBusMessageEvent(
              channelId: msg.channelId ?? fallbackChannelId,
              message: msg,
            ),
          );
        }
      }
    }
  }

  /// Parse composite Odoo 18 `MessageReactions` IDs of the form `"<messageId>_<emoji>"`.
  ({int messageId, String emoji}) _parseReactionRecordIdentity(
    Map<String, dynamic> map, {
    int fallbackMessageId = 0,
  }) {
    final rawMsg = map['message'] ?? map['message_id'];
    var msgId = rawMsg is Map
        ? _parseInt(rawMsg['id'])
        : (rawMsg is List && rawMsg.isNotEmpty
              ? _parseInt(rawMsg.first)
              : _parseInt(rawMsg));
    var content = (map['content'] ?? map['emoji'] ?? '').toString().trim();

    if ((msgId <= 0 || content.isEmpty) && map['id'] is String) {
      final rawId = map['id'] as String;
      final sep = rawId.indexOf('_');
      if (sep > 0) {
        if (msgId <= 0) {
          msgId = int.tryParse(rawId.substring(0, sep)) ?? 0;
        }
        if (content.isEmpty && sep + 1 < rawId.length) {
          content = rawId.substring(sep + 1).trim();
        }
      }
    }

    if (msgId <= 0 && fallbackMessageId > 0) {
      msgId = fallbackMessageId;
    }

    return (messageId: msgId, emoji: content);
  }

  /// Emit an [OdooReactionEvent] from an Odoo 18 Store reaction record
  /// (`MessageReactions`, `mail.message.reaction`, or inline `mail.message.reactions`).
  /// Returns `true` if a valid reaction event was emitted.
  bool _emitStoreReactionMap(
    Map<String, dynamic> map, {
    required Map<int, Map<String, dynamic>> partnersById,
    required Map<int, Map<String, dynamic>> messagesById,
    int fallbackMessageId = 0,
    int? fallbackChannelId,
  }) {
    final idInfo = _parseReactionRecordIdentity(
      map,
      fallbackMessageId: fallbackMessageId,
    );
    final msgId = idInfo.messageId;
    final content = idInfo.emoji;
    if (msgId <= 0 || content.isEmpty) return false;

    final count = _parseNullableInt(map['count']);
    final msgRec = messagesById[msgId];
    final thread = msgRec?['thread'];
    final chId = _parseNullableInt(
      map['channel_id'] ??
          msgRec?['res_id'] ??
          msgRec?['channel_id'] ??
          (thread is Map ? thread['id'] : null) ??
          fallbackChannelId,
    );

    final addedPartnerIds = <int>[];
    final addedPartnerNames = <String>[];
    final deletedPartnerIds = <int>[];

    void collectPersona(dynamic p, List<int> idsOut, List<String>? namesOut) {
      if (p is Map) {
        final pid = _parseInt(p['id'] ?? p['partner_id']);
        if (pid > 0 && !idsOut.contains(pid)) idsOut.add(pid);
        if (namesOut != null) {
          final name =
              (p['name'] ?? partnersById[pid]?['name'])?.toString().trim() ??
              '';
          if (name.isNotEmpty && !namesOut.contains(name)) {
            namesOut.add(name);
          }
        }
      } else {
        final pid = _parseInt(p);
        if (pid > 0 && !idsOut.contains(pid)) {
          idsOut.add(pid);
          if (namesOut != null) {
            final name = partnersById[pid]?['name']?.toString().trim() ?? '';
            if (name.isNotEmpty && !namesOut.contains(name)) {
              namesOut.add(name);
            }
          }
        }
      }
    }

    void collectPersonaField(dynamic rawField) {
      if (rawField is! List) return;
      for (final item in rawField) {
        if (item is List && item.length >= 2 && item[0] is String) {
          final cmd = (item[0] as String).toUpperCase();
          final targets = item[1] is List ? item[1] as List : [item[1]];
          if (cmd == 'DELETE' || cmd == 'REMOVE') {
            for (final t in targets) {
              collectPersona(t, deletedPartnerIds, null);
            }
          } else if (cmd == 'ADD' ||
              cmd == 'INSERT' ||
              cmd == 'INSERT-AND-REPLACE') {
            for (final t in targets) {
              collectPersona(t, addedPartnerIds, addedPartnerNames);
            }
          }
        } else {
          collectPersona(item, addedPartnerIds, addedPartnerNames);
        }
      }
    }

    // Odoo 18 uses `personas` (18.0) and/or `partner_ids` (18.x/19) / `partners`
    collectPersonaField(map['personas']);
    collectPersonaField(map['partner_ids']);
    collectPersonaField(map['partners']);

    final singlePid = _parseNullableInt(map['partner_id']);
    if (singlePid != null &&
        singlePid > 0 &&
        !addedPartnerIds.contains(singlePid) &&
        !deletedPartnerIds.contains(singlePid)) {
      addedPartnerIds.add(singlePid);
    }

    if (deletedPartnerIds.isNotEmpty && addedPartnerIds.isEmpty) {
      for (final delPid in deletedPartnerIds) {
        if (kDebugMode) {
          debugPrint(
            '[BUS] Reaction (Store remove) -> msg=$msgId ch=$chId partner=$delPid emoji=$content count=$count',
          );
        }
        _reactionController.add(
          OdooReactionEvent(
            messageId: msgId,
            channelId: chId,
            emoji: content,
            partnerId: delPid,
            count: count,
            isRemove: true,
          ),
        );
      }
      return true;
    }

    final isRemove = count != null && count <= 0;
    if (kDebugMode) {
      debugPrint(
        '[BUS] Reaction (Store) -> msg=$msgId ch=$chId emoji=$content count=$count added=$addedPartnerIds isRemove=$isRemove',
      );
    }
    _reactionController.add(
      OdooReactionEvent(
        messageId: msgId,
        channelId: chId,
        emoji: content,
        partnerId: singlePid ??
            (addedPartnerIds.length == 1 ? addedPartnerIds.first : null),
        partnerName: addedPartnerNames.length == 1
            ? addedPartnerNames.first
            : map['partner_name']?.toString(),
        partnerIds: addedPartnerIds,
        partnerNames: addedPartnerNames,
        count: count,
        isRemove: isRemove,
      ),
    );
    return true;
  }

  List<Map<String, dynamic>> _extractListOfMaps(dynamic raw) {
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    if (raw is Map) {
      return [raw.cast<String, dynamic>()];
    }
    return const [];
  }

  void _handleRecordInsertPayload(Map<String, dynamic> payload) {
    final data = payload['data'] is Map
        ? (payload['data'] as Map).cast<String, dynamic>()
        : payload;

    if (kDebugMode) {
      debugPrint('[BUS] mail.record/insert keys=${data.keys.toList()}');
    }

    // 1. WebRTC RTC sessions inside Odoo 18 Store insert
    final channels = data['discuss.channel'] as List?;
    if (channels != null) {
      for (final ch in channels) {
        if (ch is Map && ch['rtcSessions'] != null) {
          _rtcSessionsUpdateController.add(ch.cast<String, dynamic>());
        }
      }
    }
    final rtcSessions = data['discuss.channel.rtc.session'] as List?;
    if (rtcSessions != null && rtcSessions.isNotEmpty) {
      for (final s in rtcSessions) {
        if (s is Map && s['channelId'] != null) {
          _rtcSessionsUpdateController.add({
            'id': s['channelId'],
            'rtcSessions': [s],
            'name': s['name'],
          });
        }
      }
    }

    // 2. Partner presence updates inside `res.partner`
    final partners = data['res.partner'] as List?;
    if (partners != null) {
      for (final p in partners) {
        if (p is Map && p['im_status'] is String) {
          final pid = _parseInt(p['id']);
          if (pid > 0) {
            _presenceController.add(
              OdooPresenceEvent(
                partnerId: pid,
                imStatus: p['im_status'] as String,
              ),
            );
          }
        }
      }
    }

    // 3. Read receipts & typing status inside `discuss.channel.member`
    final members = data['discuss.channel.member'] as List?;
    if (members != null) {
      final partnersById = _indexById(data['res.partner']);
      for (final m in members) {
        if (m is Map) {
          final map = m.cast<String, dynamic>();
          final chId = _parseInt(
            map['thread'] is Map
                ? map['thread']['id']
                : (map['channel_id'] ?? map['thread_id']),
          );
          final pId = _parseInt(
            map['persona'] is Map ? map['persona']['id'] : map['partner_id'],
          );
          final seenId = _parseNullableInt(map['seen_message_id']);
          final fetchedId = _parseNullableInt(map['fetched_message_id']);
          if (chId > 0 && pId > 0 && (seenId != null || fetchedId != null)) {
            _readReceiptController.add(
              OdooReadReceiptEvent(
                channelId: chId,
                partnerId: pId,
                seenMessageId: seenId,
                fetchedMessageId: fetchedId,
              ),
            );
          }
          if (chId > 0 &&
              (map.containsKey('isTyping') || map.containsKey('is_typing'))) {
            final isTypingVal =
                (map['isTyping'] ?? map['is_typing']) == true;
            final partnerName =
                (partnersById[pId]?['name'] ??
                        (map['persona'] is Map ? map['persona']['name'] : null) ??
                        map['name'] ??
                        'Someone')
                    .toString();
            _typingController.add(
              OdooTypingEvent(
                channelId: chId,
                partnerId: pId,
                partnerName: partnerName,
                isTyping: isTypingVal,
              ),
            );
          }
        }
      }
    }

    // 4. Reactions inside Odoo 18 Store (`MessageReactions` — primary Odoo 18.0
    // model name, plus `mail.message.reaction` & `message_reactions`).
    // Supports flat persona/partner_ids lists and Store tuples `["ADD", [...]]` / `["DELETE", [...]]`.
    final partnersById = _indexById(data['res.partner']);
    final messagesById = _indexById(data['mail.message']);
    final handledStoreReactions = <String>{};

    final storeReactionRecords = <Map<String, dynamic>>[
      ..._extractListOfMaps(data['MessageReactions']),
      ..._extractListOfMaps(data['mail.message.reaction']),
      ..._extractListOfMaps(data['message_reactions']),
    ];

    for (final map in storeReactionRecords) {
      final emitted = _emitStoreReactionMap(
        map,
        partnersById: partnersById,
        messagesById: messagesById,
      );
      if (emitted) {
        final idInfo = _parseReactionRecordIdentity(map);
        if (idInfo.messageId > 0 && idInfo.emoji.isNotEmpty) {
          handledStoreReactions.add('${idInfo.messageId}:${idInfo.emoji}');
        }
      }
    }

    // 5. Message updates / inserts inside `mail.message`
    final mailMessages = data['mail.message'] as List?;
    if (mailMessages != null && mailMessages.isNotEmpty) {
      final attachmentsById = _indexById(data['ir.attachment']);
      final referencedParentIds = <int>{};
      for (final raw in mailMessages) {
        if (raw is! Map) continue;
        final rawParent =
            raw['parentMessage'] ?? raw['parent_message'] ?? raw['parent_id'];
        final pid = rawParent is Map
            ? _parseInt(rawParent['id'])
            : (rawParent is List && rawParent.isNotEmpty
                  ? _parseInt(rawParent.first)
                  : _parseInt(rawParent));
        if (pid > 0) referencedParentIds.add(pid);
      }
      for (final raw in mailMessages) {
        if (raw is! Map) continue;
        final msgMap = raw.cast<String, dynamic>();
        final msgId = _parseInt(msgMap['id']);
        if (msgId <= 0) continue;
        if (referencedParentIds.contains(msgId) && mailMessages.length > 1) {
          continue;
        }

        final hasBody = msgMap.containsKey('body');
        final hasPin = msgMap.containsKey('pinned_at');
        final hasStar = msgMap.containsKey('starred');
        final hasDate = msgMap.containsKey('date');
        final hasReactions = msgMap.containsKey('reactions');

        // Handle Odoo 18 `mail.message` Store reaction tuples:
        // - `["DELETE", [{"content": "👍", "message": 125}]]` (or `"125_👍"`)
        // - `["ADD", [{"content": "👍", "count": 1, "message": 125, "personas": [...]}]]`
        // - Direct reaction list `[{"content": "👍", "count": 1, ...}]`
        if (hasReactions && msgMap['reactions'] is List) {
          final chId = _parseNullableInt(
            msgMap['res_id'] ??
                msgMap['channel_id'] ??
                (msgMap['thread'] is Map ? msgMap['thread']['id'] : null),
          );
          for (final entry in msgMap['reactions'] as List) {
            if (entry is List && entry.length >= 2 && entry[0] is String) {
              final cmd = (entry[0] as String).toUpperCase();
              final targets = entry[1] is List ? entry[1] as List : [entry[1]];
              if (cmd == 'DELETE' || cmd == 'REMOVE') {
                for (final t in targets) {
                  String emoji = '';
                  if (t is Map) {
                    emoji = _parseReactionRecordIdentity(
                      t.cast<String, dynamic>(),
                      fallbackMessageId: msgId,
                    ).emoji;
                  } else if (t is String) {
                    final sep = t.indexOf('_');
                    emoji = (sep > 0 && sep + 1 < t.length)
                        ? t.substring(sep + 1).trim()
                        : t.trim();
                  }
                  if (emoji.isNotEmpty) {
                    if (kDebugMode) {
                      debugPrint(
                        '[BUS] Reaction (mail.message DELETE) -> msg=$msgId ch=$chId emoji=$emoji',
                      );
                    }
                    _reactionController.add(
                      OdooReactionEvent(
                        messageId: msgId,
                        channelId: chId,
                        emoji: emoji,
                        count: 0,
                        isRemove: true,
                      ),
                    );
                  }
                }
              } else if (cmd == 'ADD' ||
                  cmd == 'INSERT' ||
                  cmd == 'INSERT-AND-REPLACE') {
                for (final t in targets) {
                  if (t is Map) {
                    final tMap = t.cast<String, dynamic>();
                    final idInfo = _parseReactionRecordIdentity(
                      tMap,
                      fallbackMessageId: msgId,
                    );
                    final key = '${idInfo.messageId}:${idInfo.emoji}';
                    if (idInfo.emoji.isNotEmpty &&
                        !handledStoreReactions.contains(key)) {
                      _emitStoreReactionMap(
                        tMap,
                        partnersById: partnersById,
                        messagesById: messagesById,
                        fallbackMessageId: msgId,
                        fallbackChannelId: chId,
                      );
                      handledStoreReactions.add(key);
                    }
                  }
                }
              }
            } else if (entry is Map) {
              final eMap = entry.cast<String, dynamic>();
              final idInfo = _parseReactionRecordIdentity(
                eMap,
                fallbackMessageId: msgId,
              );
              final key = '${idInfo.messageId}:${idInfo.emoji}';
              if (idInfo.emoji.isNotEmpty &&
                  !handledStoreReactions.contains(key)) {
                _emitStoreReactionMap(
                  eMap,
                  partnersById: partnersById,
                  messagesById: messagesById,
                  fallbackMessageId: msgId,
                  fallbackChannelId: chId,
                );
                handledStoreReactions.add(key);
              }
            }
          }
        }

        if (!hasDate && (hasBody || hasPin || hasStar)) {
          final newBody = msgMap['body'] as String?;
          final pinnedAt = msgMap['pinned_at'];
          final isPinned = hasPin
              ? (pinnedAt is String && pinnedAt.isNotEmpty && pinnedAt != 'false')
              : null;
          final isDeleted = hasBody && (newBody == null || newBody.trim().isEmpty);
          _messageUpdateController.add(
            OdooMessageUpdateEvent(
              messageId: msgId,
              channelId: _parseNullableInt(msgMap['res_id'] ?? msgMap['channel_id']),
              newBody: newBody,
              isDeleted: isDeleted ? true : null,
              isPinned: isPinned,
              isStarred: hasStar ? (msgMap['starred'] == true) : null,
            ),
          );
        } else if (hasDate || hasBody) {
          final msg = _parseStoreMessage(
            msgMap,
            fallbackChannelId: _parseInt(msgMap['res_id'] ?? msgMap['channel_id']),
            partnersById: partnersById,
            attachmentsById: attachmentsById,
            messagesById: messagesById,
          );
          if (msg != null && (msg.channelId ?? 0) > 0) {
            _chatMessageController.add(
              OdooBusMessageEvent(channelId: msg.channelId!, message: msg),
            );
          }
        }
      }
    }
  }

  void _handleTypingPayload(Map<String, dynamic> payload) {
    // Support Odoo 18 normalized Store payload:
    // { "isTyping": true, "data": { "discuss.channel.member": [{ "persona": {"id": 3}, "thread": {"id": 4} }], "res.partner": [{"id": 3, "name": "Admin"}] } }
    // as well as Odoo 18 direct member payload:
    // { "isTyping": true, "persona": {"id": 3}, "thread": {"id": 4} }
    // and legacy Odoo 16/17 payload:
    // { "channel_id": 4, "partner_id": 3, "partner_name": "Admin", "is_typing": true }
    final data = payload['data'] is Map
        ? (payload['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final partnersById = _indexById(data['res.partner'] ?? payload['res.partner']);

    final rawIsTyping = payload['is_typing'] ?? payload['isTyping'];
    final defaultIsTyping = rawIsTyping is bool ? rawIsTyping : true;

    final storeMembers = data['discuss.channel.member'] ??
        payload['discuss.channel.member'];
    if (storeMembers is List && storeMembers.isNotEmpty) {
      for (final item in storeMembers) {
        if (item is! Map) continue;
        final member = item.cast<String, dynamic>();
        final thread = member['thread'] is Map
            ? (member['thread'] as Map).cast<String, dynamic>()
            : null;
        final persona = member['persona'] is Map
            ? (member['persona'] as Map).cast<String, dynamic>()
            : null;

        final channelId = _parseInt(
          thread?['id'] ??
              member['channel_id'] ??
              member['thread_id'] ??
              payload['channel_id'] ??
              payload['thread_id'],
        );
        final partnerId = _parseInt(
          persona?['id'] ?? member['partner_id'] ?? payload['partner_id'],
        );
        final partnerName =
            (partnersById[partnerId]?['name'] ??
                    persona?['name'] ??
                    member['partner_name'] ??
                    payload['partner_name'] ??
                    member['name'] ??
                    'Someone')
                .toString();
        final itemIsTyping = member['is_typing'] ?? member['isTyping'];
        final isTyping = itemIsTyping is bool ? itemIsTyping : defaultIsTyping;

        if (channelId > 0) {
          if (kDebugMode) {
            debugPrint(
              '[BUS] Typing (Store) -> channel=$channelId partner=$partnerId ($partnerName) isTyping=$isTyping',
            );
          }
          _typingController.add(
            OdooTypingEvent(
              channelId: channelId,
              partnerId: partnerId,
              partnerName: partnerName,
              isTyping: isTyping,
            ),
          );
        }
      }
      return;
    }

    final member = payload['member'] is Map
        ? (payload['member'] as Map).cast<String, dynamic>()
        : payload;
    final thread = member['thread'] is Map
        ? (member['thread'] as Map).cast<String, dynamic>()
        : (payload['thread'] is Map
              ? (payload['thread'] as Map).cast<String, dynamic>()
              : null);
    final persona = member['persona'] is Map
        ? (member['persona'] as Map).cast<String, dynamic>()
        : (payload['persona'] is Map
              ? (payload['persona'] as Map).cast<String, dynamic>()
              : null);

    final channelId = _parseInt(
      payload['channel_id'] ??
          payload['thread_id'] ??
          thread?['id'] ??
          member['channel_id'] ??
          member['thread_id'] ??
          (payload['channel'] is Map ? payload['channel']['id'] : null),
    );
    final partnerId = _parseInt(
      payload['partner_id'] ?? persona?['id'] ?? member['partner_id'],
    );
    final partnerName =
        (payload['partner_name'] ??
                partnersById[partnerId]?['name'] ??
                persona?['name'] ??
                member['name'] ??
                'Someone')
            .toString();

    if (channelId > 0) {
      if (kDebugMode) {
        debugPrint(
          '[BUS] Typing -> channel=$channelId partner=$partnerId ($partnerName) isTyping=$defaultIsTyping',
        );
      }
      _typingController.add(
        OdooTypingEvent(
          channelId: channelId,
          partnerId: partnerId,
          partnerName: partnerName,
          isTyping: defaultIsTyping,
        ),
      );
    }
  }

  void _handleReadReceiptPayload(Map<String, dynamic> payload) {
    final channelId = _parseInt(payload['channel_id'] ?? payload['id']);
    final partnerId = _parseInt(payload['partner_id']);
    final seenId = _parseNullableInt(
      payload['last_message_id'] ?? payload['seen_message_id'],
    );
    final fetchedId = _parseNullableInt(payload['fetched_message_id']);
    if (channelId > 0) {
      _readReceiptController.add(
        OdooReadReceiptEvent(
          channelId: channelId,
          partnerId: partnerId,
          seenMessageId: seenId,
          fetchedMessageId: fetchedId,
        ),
      );
    }
  }

  void _handleReactionPayload(Map<String, dynamic> payload) {
    final rawMsg = payload['message_id'] ?? payload['message'] ?? payload['id'];
    final messageId = rawMsg is Map ? _parseInt(rawMsg['id']) : _parseInt(rawMsg);
    final emoji = (payload['content'] ?? payload['emoji'] ?? '').toString().trim();
    if (messageId <= 0 || emoji.isEmpty) return;

    final action = (payload['action'] ?? 'add').toString().trim().toLowerCase();
    final isRemove = action == 'remove' || action == 'delete';
    final channelId = _parseNullableInt(
      payload['channel_id'] ?? payload['res_id'] ?? payload['thread_id'],
    );
    final partnerId = _parseNullableInt(
      payload['partner_id'] ??
          (payload['partner'] is Map ? payload['partner']['id'] : null) ??
          (payload['persona'] is Map ? payload['persona']['id'] : null),
    );
    final partnerName =
        (payload['partner_name'] ??
                (payload['partner'] is Map ? payload['partner']['name'] : null) ??
                (payload['persona'] is Map ? payload['persona']['name'] : null))
            ?.toString();

    if (kDebugMode) {
      debugPrint(
        '[BUS] Reaction -> msg=$messageId ch=$channelId partner=$partnerId emoji=$emoji action=$action',
      );
    }

    _reactionController.add(
      OdooReactionEvent(
        messageId: messageId,
        channelId: channelId,
        emoji: emoji,
        partnerId: partnerId,
        partnerName: partnerName,
        count: _parseNullableInt(payload['count']),
        isRemove: isRemove,
      ),
    );
  }

  void _handleDeletePayload(Map<String, dynamic> payload) {
    final data = payload['data'] is Map
        ? (payload['data'] as Map).cast<String, dynamic>()
        : payload;

    // Odoo 18 broadcasts `mail.record/delete` with `MessageReactions` or
    // `mail.message.reaction` when reactions are removed — handle that BEFORE
    // message deletion so removing a reaction never deletes the parent message!
    final deletedReactions = <Map<String, dynamic>>[
      ..._extractListOfMaps(data['MessageReactions']),
      ..._extractListOfMaps(data['mail.message.reaction']),
      ..._extractListOfMaps(data['message_reactions']),
    ];
    if (deletedReactions.isNotEmpty) {
      for (final map in deletedReactions) {
        final idInfo = _parseReactionRecordIdentity(map);
        if (idInfo.messageId > 0 && idInfo.emoji.isNotEmpty) {
          if (kDebugMode) {
            debugPrint(
              '[BUS] Reaction (record/delete) -> msg=${idInfo.messageId} emoji=${idInfo.emoji}',
            );
          }
          _reactionController.add(
            OdooReactionEvent(
              messageId: idInfo.messageId,
              channelId: _parseNullableInt(map['channel_id']),
              emoji: idInfo.emoji,
              partnerId: _parseNullableInt(map['partner_id']),
              count: 0,
              isRemove: true,
            ),
          );
        }
      }
      if (!data.containsKey('message_ids') &&
          !data.containsKey('mail.message')) {
        return;
      }
    }

    final ids = data['message_ids'] as List?;
    if (ids != null) {
      for (final rawId in ids) {
        final id = _parseInt(rawId);
        if (id > 0) {
          _messageUpdateController.add(
            OdooMessageUpdateEvent(messageId: id, isDeleted: true),
          );
        }
      }
    }
    final singleId = _parseInt(data['message_id'] ?? data['id']);
    if (singleId > 0) {
      _messageUpdateController.add(
        OdooMessageUpdateEvent(
          messageId: singleId,
          channelId: _parseNullableInt(data['channel_id']),
          isDeleted: true,
        ),
      );
    }
  }

  void _handlePresencePayload(Map<String, dynamic> payload) {
    final partners = payload['res.partner'] as List?;
    if (partners != null) {
      for (final p in partners) {
        if (p is Map && p['im_status'] is String) {
          final pid = _parseInt(p['id']);
          if (pid > 0) {
            _presenceController.add(
              OdooPresenceEvent(
                partnerId: pid,
                imStatus: p['im_status'] as String,
              ),
            );
          }
        }
      }
      return;
    }
    final pid = _parseInt(payload['partner_id'] ?? payload['id']);
    final status = payload['im_status'] as String?;
    if (pid > 0 && status != null) {
      _presenceController.add(
        OdooPresenceEvent(partnerId: pid, imStatus: status),
      );
    }
  }

  Map<int, Map<String, dynamic>> _indexById(dynamic list) {
    final map = <int, Map<String, dynamic>>{};
    if (list is List) {
      for (final item in list) {
        if (item is Map) {
          final id = _parseInt(item['id']);
          if (id > 0) map[id] = item.cast<String, dynamic>();
        }
      }
    }
    return map;
  }

  ChatMessageModel? _parseStoreMessage(
    Map<String, dynamic> m, {
    required int fallbackChannelId,
    required Map<int, Map<String, dynamic>> partnersById,
    required Map<int, Map<String, dynamic>> attachmentsById,
    Map<int, Map<String, dynamic>> messagesById = const {},
  }) {
    final id = _parseInt(m['id']);
    if (id <= 0) return null;

    Map<String, dynamic>? resolveAuthor(dynamic rawAuthor) {
      if (rawAuthor is Map) {
        final rawMap = rawAuthor.cast<String, dynamic>();
        final authorId = _parseInt(rawMap['id']);
        if (authorId > 0 && partnersById.containsKey(authorId)) {
          return {
            ...partnersById[authorId]!,
            ...rawMap,
            if (rawMap['name'] == null ||
                rawMap['name'].toString().trim().isEmpty)
              'name': partnersById[authorId]!['name'],
          };
        }
        return rawMap;
      } else if (rawAuthor is List && rawAuthor.length >= 2) {
        final authorId = _parseInt(rawAuthor[0]);
        final partner = partnersById[authorId];
        return {
          if (partner != null) ...partner,
          'id': authorId,
          'name': rawAuthor[1]?.toString() ?? partner?['name'] ?? 'User',
        };
      } else if (rawAuthor is int && partnersById.containsKey(rawAuthor)) {
        return partnersById[rawAuthor];
      } else if (rawAuthor is int && rawAuthor > 0) {
        return {'id': rawAuthor, 'name': 'User $rawAuthor'};
      }
      return null;
    }

    List<Map<String, dynamic>> resolveAttachments(dynamic rawAtts) {
      final list = <Map<String, dynamic>>[];
      if (rawAtts is List) {
        for (final a in rawAtts) {
          if (a is Map) {
            list.add(a.cast<String, dynamic>());
          } else if (a is int && attachmentsById.containsKey(a)) {
            list.add(attachmentsById[a]!);
          }
        }
      }
      return list;
    }

    final authorMap = resolveAuthor(m['author'] ?? m['author_id']);
    final resolvedAttachments = resolveAttachments(
      m['attachments'] ?? m['attachment_ids'],
    );

    final enriched = Map<String, dynamic>.from(m);
    if (authorMap != null) enriched['author'] = authorMap;
    if (resolvedAttachments.isNotEmpty) {
      enriched['attachments'] = resolvedAttachments;
    }

    // Resolve normalized Odoo 18 `parentMessage` / `parent_id` references so
    // replies carry the quoted message's body, author, and attachment preview.
    final rawParent =
        m['parentMessage'] ?? m['parent_message'] ?? m['parent_id'];
    if (rawParent != null && rawParent != false) {
      final parentId = rawParent is Map
          ? _parseInt(rawParent['id'])
          : (rawParent is List && rawParent.isNotEmpty
                ? _parseInt(rawParent.first)
                : _parseInt(rawParent));
      Map<String, dynamic>? parentMap;
      if (rawParent is Map) {
        parentMap = Map<String, dynamic>.from(
          rawParent.cast<String, dynamic>(),
        );
        if (parentId > 0 && messagesById.containsKey(parentId)) {
          parentMap = {...messagesById[parentId]!, ...parentMap};
        }
      } else if (parentId > 0 && messagesById.containsKey(parentId)) {
        parentMap = Map<String, dynamic>.from(messagesById[parentId]!);
      }
      if (parentMap != null) {
        final pAuthor = resolveAuthor(
          parentMap['author'] ?? parentMap['author_id'],
        );
        if (pAuthor != null) parentMap['author'] = pAuthor;
        final pAtts = resolveAttachments(
          parentMap['attachments'] ?? parentMap['attachment_ids'],
        );
        if (pAtts.isNotEmpty) parentMap['attachments'] = pAtts;
        enriched['parentMessage'] = parentMap;
      }
    }

    enriched['channel_id'] ??=
        _parseNullableInt(m['res_id']) ??
        (fallbackChannelId > 0 ? fallbackChannelId : null);

    return ChatMessageModel.fromJson(enriched);
  }

  int _parseInt(dynamic v) {
    if (v is int) return v;
    if (v == null || v == false) return 0;
    return int.tryParse(v.toString()) ?? 0;
  }

  int? _parseNullableInt(dynamic v) {
    if (v == null || v == false) return null;
    if (v is int) return v;
    return int.tryParse(v.toString());
  }

  void _dispatchPeerNotification(int senderSessionId, dynamic notifContent) {
    try {
      Map<String, dynamic> parsed;
      if (notifContent is String) {
        parsed = jsonDecode(notifContent) as Map<String, dynamic>;
      } else if (notifContent is Map) {
        parsed = notifContent.cast<String, dynamic>();
      } else {
        return;
      }

      final event = parsed['event'] as String? ?? 'unknown';
      final channelId = parsed['channelId'] as int? ?? 0;
      final payload =
          (parsed['payload'] as Map?)?.cast<String, dynamic>() ?? {};
      final sequence = parsed['sequence'] as int? ?? 0;

      final notif = OdooPeerNotification(
        senderSessionId: senderSessionId,
        event: event,
        channelId: channelId,
        payload: payload,
        sequence: sequence,
      );

      _peerNotificationController.add(notif);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[BUS] Failed to parse peer notification: $e');
      }
    }
  }

  void _handleError(dynamic err) {
    if (kDebugMode) debugPrint('[BUS] WebSocket error: $err');
    _setStatus(BusStatus.error);
    _scheduleReconnect();
  }

  void _handleDone() {
    if (kDebugMode) debugPrint('[BUS] WebSocket closed by server.');
    _setStatus(BusStatus.disconnected);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_isDisposed) return;
    _keepAliveTimer?.cancel();
    _subscription?.cancel();
    _socket?.close();
    _socket = null;

    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySeconds =
        (_reconnectAttempts <= 3) ? 2 : (_reconnectAttempts <= 6 ? 5 : 10);
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (!_isDisposed && _status != BusStatus.connected) {
        connect();
      }
    });
  }

  void _setStatus(BusStatus status) {
    _status = status;
    _statusController.add(status);
    onStatusChange?.call(status);
  }

  /// Disconnect and release socket resources (e.g. on logout)
  Future<void> disconnect() async {
    _isDisposed = true;
    _reconnectTimer?.cancel();
    _keepAliveTimer?.cancel();
    await _connectivitySub?.cancel();
    _connectivitySub = null;
    await _subscription?.cancel();
    await _socket?.close();
    _socket = null;
    _channels.clear();
    _lastNotificationId = 0;
    _reconnectAttempts = 0;
    _setStatus(BusStatus.disconnected);
  }
}
