import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/call_model.dart';
import '../services/odoo_api.dart';
import '../services/signaling_service.dart';
import '../services/rtc_call_service.dart';
import '../services/rtc_logger.dart';
import '../services/call_signaling_service.dart';
import '../services/webrtc_service.dart';
import '../services/odoo_rtc_service.dart';
import '../services/callkit_service.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../chat/data/providers/chat_api_provider.dart';
import '../../../chat/data/services/chat_api_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../config.dart';

/// Odoo API Service Provider
final odooApiProvider = Provider<OdooApi>((ref) {
  return OdooApi();
});

/// Signaling Service Provider
final signalingServiceProvider = Provider<SignalingService>((ref) {
  final api = ref.watch(odooApiProvider);
  return SignalingService(api);
});

/// Central WebRTC Audio Call Service Provider
final rtcCallServiceProvider = ChangeNotifierProvider<RtcCallService>((ref) {
  final api = ref.watch(odooApiProvider);
  final signaling = ref.watch(signalingServiceProvider);
  final service = RtcCallService(odooApi: api, signalingService: signaling);
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// RTC Logger Provider
final rtcLoggerProvider = ChangeNotifierProvider<RtcLogger>((ref) {
  return RtcLogger.instance;
});

/// Legacy Providers (for existing custom call screens and services)
final callSignalingServiceProvider = Provider<CallSignalingService>((ref) {
  return CallSignalingService();
});

final webrtcServiceProvider = Provider<WebRtcService>((ref) {
  final service = WebRtcService();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// Odoo 18 Direct RTC Service Provider (v2)
final odooRtcServiceProvider = Provider<OdooRtcService>((ref) {
  final cookie = StorageService.instance.getSessionCookieSync() ?? '';
  final service = OdooRtcService(
    baseUrl: ApiConstants.serverUrl,
    sessionId: cookie,
  );

  // Hook into shared OdooBusService
  final peerSub = OdooBusService.instance.peerNotifications.listen((n) {
    service.handlePeerNotification(
      sender: n.senderSessionId,
      event: n.event,
      channelId: n.channelId,
      payload: n.payload,
    );
  });
  final endSub = OdooBusService.instance.sessionEnded.listen(
    service.handleSessionEnded,
  );

  ref.onDispose(() {
    peerSub.cancel();
    endSub.cancel();
    service.dispose();
  });
  return service;
});

/// CallStateData representation
class CallStateData {
  final CallModel? activeCall;
  final CallState status;
  final bool isIncoming;
  final bool isMuted;
  final bool isVideoOff;
  final bool isSpeakerOn;
  final int durationSeconds;
  final String? error;
  final int? channelId;
  final int? remoteSessionId;
  final String? partnerName;

  CallStateData({
    this.activeCall,
    this.status = CallState.idle,
    this.isIncoming = false,
    this.isMuted = false,
    this.isVideoOff = true,
    this.isSpeakerOn = true,
    this.durationSeconds = 0,
    this.error,
    this.channelId,
    this.remoteSessionId,
    this.partnerName,
  });

  CallStateData copyWith({
    CallModel? activeCall,
    CallState? status,
    bool? isIncoming,
    bool? isMuted,
    bool? isVideoOff,
    bool? isSpeakerOn,
    int? durationSeconds,
    String? error,
    int? channelId,
    int? remoteSessionId,
    String? partnerName,
    bool clearActiveCall = false,
  }) {
    return CallStateData(
      activeCall: clearActiveCall ? null : (activeCall ?? this.activeCall),
      status: status ?? this.status,
      isIncoming: isIncoming ?? this.isIncoming,
      isMuted: isMuted ?? this.isMuted,
      isVideoOff: isVideoOff ?? this.isVideoOff,
      isSpeakerOn: isSpeakerOn ?? this.isSpeakerOn,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      error: error,
      channelId: channelId ?? this.channelId,
      remoteSessionId: remoteSessionId ?? this.remoteSessionId,
      partnerName: partnerName ?? this.partnerName,
    );
  }
}

/// Unified CallManagerNotifier connecting to RtcCallService
class CallManagerNotifier extends StateNotifier<CallStateData> {
  final RtcCallService _rtcService;
  final WebRtcService _webrtc;
  final ChatApiService _chatApi;
  StreamSubscription? _rtcSessionsSub;
  StreamSubscription? _sessionEndedSub;
  bool _isEndingCall = false;

  CallManagerNotifier(this._rtcService, this._webrtc, this._chatApi)
    : super(CallStateData()) {
    _rtcService.addListener(_syncState);
    _initBusListeners();
  }

  void _initBusListeners() {
    _rtcSessionsSub?.cancel();
    _rtcSessionsSub = OdooBusService.instance.rtcSessionsUpdate.listen(
      _handleRtcSessionsUpdate,
    );

    _sessionEndedSub?.cancel();
    _sessionEndedSub = OdooBusService.instance.sessionEnded.listen((sessionId) {
      if (!mounted) return;
      if (state.status == CallState.ringing && state.isIncoming) {
        if (state.remoteSessionId == null ||
            state.remoteSessionId == sessionId) {
          RtcLogger.instance.log(
            'Caller cancelled the incoming call (session $sessionId ended)',
            tag: 'CALL-NOTIF',
          );
          endCall();
          if (state.activeCall?.id != null) {
            CallKitService.endCallStatic(state.activeCall!.id);
          }
        }
      }
    });
  }

  void _handleRtcSessionsUpdate(Map<String, dynamic> data) {
    if (!mounted) return;
    if (!PremiumEntitlementService.instance.canReceiveCalls) {
      return; // Premium-only calling: never surface incoming calls for free users
    }
    final chId = data['id'] as int?;
    if (chId == null || chId <= 0) return;

    // If we are already engaged in a call or dialing, ignore channel session updates
    if (state.status != CallState.idle ||
        _rtcService.status != CallStatus.idle) {
      return;
    }

    final rtcSessions = data['rtcSessions'];
    int? remoteSessionId;
    String callerName = data['name'] as String? ?? 'Odoo User';

    if (rtcSessions is List) {
      for (final s in rtcSessions) {
        if (s is Map && s['id'] != null) {
          final id = s['id'] as int;
          if (id != _rtcService.selfSessionId) {
            remoteSessionId = id;
            if (s['name'] != null) callerName = s['name'].toString();
            break;
          }
        } else if (s is List &&
            s.length == 2 &&
            s[0] == 'ADD' &&
            s[1] is List) {
          for (final item in s[1]) {
            if (item is int && item != _rtcService.selfSessionId) {
              remoteSessionId = item;
              break;
            } else if (item is Map && item['id'] != null) {
              final id = item['id'] as int;
              if (id != _rtcService.selfSessionId) {
                remoteSessionId = id;
                if (item['name'] != null) callerName = item['name'].toString();
                break;
              }
            }
          }
        }
      }
    }

    if (remoteSessionId != null) {
      RtcLogger.instance.log(
        'Incoming Odoo 18 call detected on channel $chId from remote session $remoteSessionId ($callerName)',
        tag: 'CALL-NOTIF',
      );
      showIncomingCall(
        channelId: chId,
        callerName: callerName,
        remoteSessionId: remoteSessionId,
      );
      try {
        CallKitService.showIncomingCallStatic(
          callId: chId,
          callerName: callerName,
          callType: CallType.audio,
        );
      } catch (_) {}
    }
  }

  void _syncState() {
    if (!mounted) return;

    CallState mappedStatus;
    switch (_rtcService.status) {
      case CallStatus.idle:
        // Do not stomp an ending/ended state immediately
        if (state.status == CallState.ended ||
            state.status == CallState.failed ||
            state.status == CallState.rejected ||
            state.status == CallState.cancelled) {
          return;
        }
        mappedStatus = CallState.idle;
        break;
      case CallStatus.ringing:
        mappedStatus = CallState.ringing;
        break;
      case CallStatus.connecting:
        mappedStatus = CallState.connecting;
        break;
      case CallStatus.connected:
        mappedStatus = CallState.connected;
        break;
      case CallStatus.ended:
        mappedStatus = CallState.ended;
        break;
      case CallStatus.failed:
        mappedStatus = CallState.failed;
        break;
    }

    state = state.copyWith(
      status: mappedStatus,
      isMuted: _rtcService.isMuted,
      isVideoOff: _rtcService.isVideoOff,
      isSpeakerOn: _rtcService.isSpeakerOn,
      durationSeconds: _rtcService.callDuration,
    );
  }

  /// Start a 1-to-1 call on an Odoo Discuss channel (Premium-only feature).
  Future<bool> startCall({
    int? channelId,
    required int calleePartnerId,
    String? calleeName,
    CallType callType = CallType.audio,
  }) async {
    final isVideoCall = callType == CallType.video;
    if (!PremiumEntitlementService.instance.current.canMakeCall(
      isVideo: isVideoCall,
    )) {
      RtcLogger.instance.log(
        'Blocked outgoing ${callType.toJson()} call: Premium subscription required.',
        tag: 'CALL-AUTH',
      );
      state = state.copyWith(
        status: CallState.idle,
        clearActiveCall: true,
        error: 'Voice & Video calling requires a Premium subscription.',
      );
      return false;
    }

    _isEndingCall = false;
    final displayName = calleeName ?? 'Contact #$calleePartnerId';
    int targetChannelId = channelId ?? 0;

    // IMMEDIATE STATE LOCK: Enter connecting state immediately to block incoming call updates
    state = state.copyWith(
      activeCall: CallModel(
        id: targetChannelId,
        callType: callType,
        state: CallState.connecting,
        startTime: DateTime.now(),
        caller: CallParticipant(
          partnerId: _rtcService.selfSessionId ?? 0,
          name: 'Me',
        ),
        callee: CallParticipant(partnerId: calleePartnerId, name: displayName),
      ),
      status: CallState.connecting,
      isIncoming: false,
      channelId: targetChannelId,
      partnerName: displayName,
      isVideoOff: callType == CallType.audio,
    );

    if (targetChannelId <= 0) {
      try {
        final res = await _chatApi.createChannel(
          partnerId: calleePartnerId,
          channelId: targetChannelId > 0 ? targetChannelId : null,
        );
        if (res.success && res.data != null) {
          targetChannelId = res.data!.channel.id;
        }
      } catch (e) {
        RtcLogger.instance.log(
          'Failed to resolve channel for partner $calleePartnerId: $e',
          tag: 'CALL',
        );
      }
    }
    if (targetChannelId <= 0) {
      targetChannelId = CallConfig.defaultChannelId;
    }

    // Update state with resolved channel id
    state = state.copyWith(
      channelId: targetChannelId,
      activeCall: state.activeCall?.copyWith(id: targetChannelId),
    );

    OdooBusService.instance.addChannel('discuss.channel_$targetChannelId');
    OdooBusService.instance.addChannel('channel_$targetChannelId');

    final isVideo = callType == CallType.video;
    final success = await _rtcService.joinCall(
      channelId: targetChannelId,
      isVideo: isVideo,
    );
    if (!mounted) return success;

    if (!success) {
      state = state.copyWith(status: CallState.failed);
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted && state.status == CallState.failed) {
          state = state.copyWith(status: CallState.idle, clearActiveCall: true);
        }
      });
    }
    return success;
  }

  Future<void> startAudioCall({
    int? channelId,
    required int partnerId,
    String? channelName,
  }) async {
    await startCall(
      channelId: channelId,
      calleePartnerId: partnerId,
      calleeName: channelName,
      callType: CallType.audio,
    );
  }

  void showIncomingCall({
    required int channelId,
    required String callerName,
    int? remoteSessionId,
  }) {
    if (!mounted) return;
    if (!PremiumEntitlementService.instance.canReceiveCalls) return;
    if (state.status != CallState.idle) return;

    state = state.copyWith(
      activeCall: CallModel(
        id: channelId,
        callType: CallType.audio,
        state: CallState.ringing,
        startTime: DateTime.now(),
        caller: CallParticipant(partnerId: 0, name: callerName),
        callee: CallParticipant(partnerId: 1, name: 'Me'),
      ),
      status: CallState.ringing,
      isIncoming: true,
      channelId: channelId,
      partnerName: callerName,
      remoteSessionId: remoteSessionId,
    );
  }

  void setIncomingCallFromPush({
    required int callId,
    required String callerName,
    required CallType callType,
  }) {
    if (!mounted) return;
    if (!PremiumEntitlementService.instance.canReceiveCalls) return;
    if (state.status != CallState.idle) return;

    state = state.copyWith(
      activeCall: CallModel(
        id: callId,
        callType: callType,
        state: CallState.ringing,
        startTime: DateTime.now(),
        caller: CallParticipant(partnerId: 0, name: callerName),
        callee: CallParticipant(partnerId: 1, name: 'Me'),
      ),
      status: CallState.ringing,
      isIncoming: true,
      channelId: callId,
      partnerName: callerName,
    );
  }

  void handleBusEvent(String eventName, Map<String, dynamic> payload) {
    if (eventName == 'incoming' || eventName == 'call') {
      if (!PremiumEntitlementService.instance.canReceiveCalls) return;
      final callId =
          int.tryParse(payload['call_id']?.toString() ?? '') ??
          int.tryParse(payload['channel_id']?.toString() ?? '') ??
          CallConfig.defaultChannelId;
      final callerName = payload['caller_name'] as String? ?? 'Incoming Call';
      showIncomingCall(channelId: callId, callerName: callerName);
    } else if (eventName == 'reject' ||
        eventName == 'cancel' ||
        eventName == 'end') {
      endCall();
    }
  }

  Future<bool> acceptCall() async {
    if (!PremiumEntitlementService.instance.canReceiveCalls) return false;
    if (state.status != CallState.ringing) return false;

    final channelId = state.activeCall?.id ?? _rtcService.channelId;
    if (channelId <= 0) return false;

    if (mounted) {
      state = state.copyWith(status: CallState.connecting);
    }
    final isVideo = state.activeCall?.callType == CallType.video;
    final success = await _rtcService.joinCall(
      channelId: channelId,
      isVideo: isVideo,
    );
    if (!mounted) return success;

    if (!success) {
      state = state.copyWith(status: CallState.failed);
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted && state.status == CallState.failed) {
          state = state.copyWith(status: CallState.idle, clearActiveCall: true);
        }
      });
    }
    return success;
  }

  Future<void> rejectCall({String reason = 'rejected'}) async {
    if (_isEndingCall) return;
    _isEndingCall = true;

    if (state.activeCall != null) {
      final record = state.activeCall!.copyWith(state: CallState.rejected);
      StorageService.instance.saveCallRecord(record.toJson());
    }
    await _rtcService.hangUp();
    if (!mounted) return;
    state = state.copyWith(status: CallState.rejected);

    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) {
        state = state.copyWith(status: CallState.idle, clearActiveCall: true);
        _isEndingCall = false;
      }
    });
  }

  Future<void> cancelCall([int? callId]) async {
    if (_isEndingCall) return;
    _isEndingCall = true;

    if (state.activeCall != null) {
      final record = state.activeCall!.copyWith(state: CallState.cancelled);
      StorageService.instance.saveCallRecord(record.toJson());
    }
    await _rtcService.hangUp();
    if (!mounted) return;
    state = state.copyWith(status: CallState.cancelled);

    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) {
        state = state.copyWith(status: CallState.idle, clearActiveCall: true);
        _isEndingCall = false;
      }
    });
  }

  Future<void> endCall() async {
    if (_isEndingCall) return;
    _isEndingCall = true;

    if (state.activeCall != null) {
      final record = state.activeCall!.copyWith(
        state: CallState.ended,
        duration: _rtcService.callDuration,
      );
      StorageService.instance.saveCallRecord(record.toJson());
    }
    await _rtcService.hangUp();
    if (!mounted) return;
    state = state.copyWith(status: CallState.ended);

    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) {
        state = state.copyWith(status: CallState.idle, clearActiveCall: true);
        _isEndingCall = false;
      }
    });
  }

  void toggleMute() {
    _rtcService.toggleMute();
    state = state.copyWith(isMuted: _rtcService.isMuted);
  }

  Future<void> toggleSpeaker() async {
    await _rtcService.toggleSpeaker();
    if (!mounted) return;
    state = state.copyWith(isSpeakerOn: _rtcService.isSpeakerOn);
  }

  Future<void> toggleVideo() async {
    await _rtcService.toggleVideo();
    _webrtc.toggleVideo();
    if (!mounted) return;
    state = state.copyWith(isVideoOff: _rtcService.isVideoOff);
  }

  void switchCamera() {
    _rtcService.switchCamera();
    _webrtc.switchCamera();
  }

  void toggleScreenShare() {
    _rtcService.toggleScreenShare();
  }

  @override
  void dispose() {
    _rtcSessionsSub?.cancel();
    _sessionEndedSub?.cancel();
    _rtcService.removeListener(_syncState);
    super.dispose();
  }
}

final callManagerProvider =
    StateNotifierProvider<CallManagerNotifier, CallStateData>((ref) {
      final rtcService = ref.read(rtcCallServiceProvider);
      final webrtc = ref.read(webrtcServiceProvider);
      final chatApi = ref.read(chatApiServiceProvider);
      return CallManagerNotifier(rtcService, webrtc, chatApi);
    });
