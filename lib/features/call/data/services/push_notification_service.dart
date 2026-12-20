import 'dart:async';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/config/app_environment.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../firebase_options.dart';
import '../models/call_model.dart';
import '../providers/call_provider.dart';
import 'call_signaling_service.dart';
import 'callkit_service.dart';
import 'push_registration_manager.dart';

bool _isCallNotification(Map<String, dynamic> data, RemoteNotification? notif) {
  final action = (data['action'] ?? data['type'] ?? data['event'] ?? '')
      .toString()
      .toLowerCase();
  if (action == 'incoming' ||
      action == 'call' ||
      action == 'webrtc_call' ||
      action == 'incoming_call' ||
      action == 'invite') {
    return true;
  }
  if (data.containsKey('call_type') ||
      data.containsKey('callType') ||
      data.containsKey('rtc_session_id')) {
    return true;
  }
  final text =
      '${data['title'] ?? ''} ${data['body'] ?? ''} ${notif?.title ?? ''} ${notif?.body ?? ''}'
          .toLowerCase();
  if ((text.contains('call') ||
          text.contains('calling') ||
          text.contains('incoming')) &&
      (data.containsKey('channel_id') ||
          data.containsKey('call_id') ||
          data.containsKey('id'))) {
    return true;
  }
  return false;
}

bool _isCallCancellation(Map<String, dynamic> data) {
  final action = (data['action'] ?? data['type'] ?? data['event'] ?? '')
      .toString()
      .toLowerCase();
  return action == 'cancel' ||
      action == 'ended' ||
      action == 'rejected' ||
      action == 'hangup' ||
      action == 'end';
}

int? _extractCallId(Map<String, dynamic> data) {
  final raw =
      data['call_id'] ?? data['channel_id'] ?? data['channelId'] ?? data['id'];
  return int.tryParse(raw?.toString() ?? '');
}

String _extractCallerName(
  Map<String, dynamic> data,
  RemoteNotification? notif,
) {
  return data['caller_name'] as String? ??
      data['sender_name'] as String? ??
      data['user_name'] as String? ??
      data['name'] as String? ??
      data['title'] as String? ??
      notif?.title ??
      'Incoming Call';
}

CallType _extractCallType(Map<String, dynamic> data) {
  final raw = (data['call_type'] ?? data['callType'] ?? data['type'] ?? '')
      .toString()
      .toLowerCase();
  return raw.contains('video') ? CallType.video : CallType.audio;
}

String _buildDedupKey(RemoteMessage message) {
  final data = message.data;
  final msgId = data['message_id'] ?? data['id'];
  final chId = data['channel_id'] ?? data['channelId'] ?? '';
  if (msgId != null && msgId.toString().isNotEmpty) {
    return 'msg_${chId}_$msgId';
  }
  if (message.messageId != null && message.messageId!.isNotEmpty) {
    return 'fcm_${message.messageId}';
  }
  return '';
}

/// Top-level background FCM handler (runs in headless isolate when background/terminated).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  await StorageService.init();

  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
  } catch (e) {
    if (kDebugMode) {
      debugPrint('[Push Background] Firebase.initializeApp error: $e');
    }
  }

  final data = message.data;
  final callId = _extractCallId(data);

  // 1. Incoming Call (strictly gated by Premium calling entitlement)
  if (_isCallNotification(data, message.notification)) {
    if (!PremiumEntitlementService.instance.canReceiveCalls) {
      if (kDebugMode) {
        debugPrint(
          '[Push Background] Ignored incoming call push: Premium required.',
        );
      }
      return;
    }
    if (callId != null) {
      final callerName = _extractCallerName(data, message.notification);
      final callType = _extractCallType(data);
      await CallKitService.showIncomingCallStatic(
        callId: callId,
        callerName: callerName,
        callType: callType,
        avatar: data['avatar'] as String?,
      );
    }
    return;
  }

  // 2. Call Cancellation / End
  if (_isCallCancellation(data)) {
    if (callId != null) {
      await CallKitService.endCallStatic(callId);
      await NotificationService.instance.cancel(callId);
    }
    return;
  }

  // 3. Chat Message Notification (avoid duplicates when OS already displayed
  // an Android notification payload; data-only pushes render rich MessagingStyle + Quick Reply!)
  if (Platform.isAndroid && message.notification != null) {
    return;
  }

  final senderName =
      data['sender_name'] as String? ??
      data['name'] as String? ??
      data['title'] as String? ??
      message.notification?.title ??
      'New Message';
  final messageText =
      data['message'] as String? ??
      data['body'] as String? ??
      message.notification?.body ??
      'Sent you a message';

  final channelId = int.tryParse(
    (data['channel_id'] ?? data['channelId'] ?? data['res_id'])?.toString() ??
        '',
  );
  final cleanGroup = NotificationService.cleanGroupName(data['group_name']);
  final notifId = NotificationService.channelNotificationId(
    channelId,
    fallbackKey: senderName,
  );

  await NotificationService.instance.initialize(
    requestPermissions: false,
    isBackgroundIsolate: true,
  );
  await NotificationService.instance.showChatNotification(
    id: notifId,
    title: senderName,
    body: messageText,
    payload: data.isNotEmpty
        ? data
        : {'title': senderName, 'body': messageText},
    avatarBase64: data['avatar'] as String?,
    groupName: cleanGroup,
    dedupKey: _buildDedupKey(message),
  );
}

final pushNotificationServiceProvider = Provider<PushNotificationService>((
  ref,
) {
  final signaling = ref.watch(callSignalingServiceProvider);
  final service = PushNotificationService(signaling);
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

class PushNotificationService {
  // ignore: unused_field
  final CallSignalingService _signaling;
  final PushRegistrationManager _registrationManager;
  bool _initialized = false;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onOpenedSub;

  PushNotificationService(
    this._signaling, {
    PushRegistrationManager? registrationManager,
  }) : _registrationManager =
           registrationManager ?? PushRegistrationManager.shared;

  PushRegistrationMode get registrationMode => _registrationManager.mode;

  Future<void> initialize({bool force = false}) async {
    if (_initialized && !force) return;

    try {
      try {
        if (Firebase.apps.isEmpty) {
          await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform,
          );
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[Push] Firebase already initialized: $e');
        }
      }

      final messaging = FirebaseMessaging.instance;

      // 1. iOS foreground presentation: disable OS duplicate banner so our
      // NotificationService handles active-chat suppression & MessagingStyle cleanly.
      await messaging.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );

      // 2. Attach foreground & tap listeners before triggering registration.
      // Handle Foreground FCM Messages
      await _onMessageSub?.cancel();
      _onMessageSub = FirebaseMessaging.onMessage.listen((
        RemoteMessage message,
      ) async {
        final data = message.data;
        final callId = _extractCallId(data);

        if (_isCallNotification(data, message.notification)) {
          if (!PremiumEntitlementService.instance.canReceiveCalls) {
            if (kDebugMode) {
              debugPrint(
                '[Push] Ignored foreground incoming call push: Premium required.',
              );
            }
            return;
          }
          if (callId != null) {
            final callerName = _extractCallerName(data, message.notification);
            final callType = _extractCallType(data);
            await CallKitService.showIncomingCallStatic(
              callId: callId,
              callerName: callerName,
              callType: callType,
              avatar: data['avatar'] as String?,
            );
          }
          return;
        }

        if (_isCallCancellation(data)) {
          if (callId != null) {
            await CallKitService.endCallStatic(callId);
            await NotificationService.instance.cancel(callId);
          }
          return;
        }

        final channelId = int.tryParse(
          (data['channel_id'] ?? data['channelId'] ?? data['res_id'])
                  ?.toString() ??
              '',
        );

        // Suppress if user is actively viewing this chat
        if (channelId != null &&
            channelId > 0 &&
            NotificationService.instance.activeChannelId == channelId) {
          return;
        }

        // Suppress if user muted this conversation locally
        final muted = await StorageService.instance.getMutedConversationKeys();
        final partnerId = int.tryParse(
          (data['partner_id'] ?? data['sender_id'])?.toString() ?? '',
        );
        final isGroup = NotificationService.isGroupPayload(data);
        final cleanGroup = NotificationService.cleanGroupName(
          data['group_name'],
        );
        final convKey = isGroup
            ? 'grp_${channelId ?? 0}'
            : 'dm_${partnerId ?? 0}';
        if (muted.contains(convKey)) return;

        final senderName =
            data['sender_name'] as String? ??
            data['name'] as String? ??
            data['title'] as String? ??
            message.notification?.title ??
            'New Message';
        final messageText =
            data['message'] as String? ??
            data['body'] as String? ??
            message.notification?.body ??
            'Sent you a message';

        final notifId = NotificationService.channelNotificationId(
          channelId,
          fallbackKey: senderName,
        );

        await NotificationService.instance.showChatNotification(
          id: notifId,
          title: senderName,
          body: messageText,
          payload: data.isNotEmpty
              ? data
              : {'title': senderName, 'body': messageText},
          avatarBase64: data['avatar'] as String?,
          groupName: cleanGroup,
          dedupKey: _buildDedupKey(message),
        );
      });

      // 5. Handle Background Notification Tap
      await _onOpenedSub?.cancel();
      _onOpenedSub = FirebaseMessaging.onMessageOpenedApp.listen((
        RemoteMessage message,
      ) {
        NotificationService.handleNotificationPayload(message.data);
      });

      // 5. Handle Terminated Launch Tap
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        NotificationService.handleNotificationPayload(initialMessage.data);
      }

      // 6. Initialize centralized registration manager (attaches listeners
      // once before calling register()/getToken(), avoids duplicate permission
      // prompts, handles bounded iOS APNs wait, rotation, retries & sync).
      await _registrationManager.initializeAndRegister(checkPermissions: true);

      _initialized = true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Push] Error initializing PushNotificationService: $e');
      }
    }
  }

  /// Trigger registration for the active mode (FID or legacy token) and sync
  /// with backend when authenticated.
  Future<String?> fetchAndSyncFcmToken() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      return await _registrationManager.triggerRegistration();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FCM] ERROR triggering push registration: $e');
      }
      return null;
    }
  }

  /// Sync an explicit push identifier to the Odoo backend (`/api/save_fcm_token`)
  /// using the active build's identifier type.
  Future<bool> saveFcmTokenToDatabase(String token) async {
    final result = await _registrationManager.syncExplicitIdentifier(
      identifier: token,
      type: _registrationManager.activeIdentifierType,
      reason: 'service_call',
    );
    return result.isSuccess;
  }

  /// Retry any pending push registration synchronization (e.g. after app resume
  /// or connectivity recovery).
  Future<void> retryPendingRegistrationSync() {
    return _registrationManager.retryPendingSync();
  }

  /// Cancel active notification and registration subscriptions cleanly.
  Future<void> dispose() async {
    await _onMessageSub?.cancel();
    await _onOpenedSub?.cancel();
    _onMessageSub = null;
    _onOpenedSub = null;
    _initialized = false;
    await _registrationManager.dispose();
  }
}
