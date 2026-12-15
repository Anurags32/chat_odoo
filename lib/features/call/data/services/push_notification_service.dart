import 'dart:async';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../firebase_options.dart';
import '../models/call_model.dart';
import '../providers/call_provider.dart';
import 'call_signaling_service.dart';
import 'callkit_service.dart';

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
    payload: data.isNotEmpty ? data : {'title': senderName, 'body': messageText},
    avatarBase64: data['avatar'] as String?,
    groupName: cleanGroup,
    dedupKey: _buildDedupKey(message),
  );
}

final pushNotificationServiceProvider = Provider<PushNotificationService>((
  ref,
) {
  final signaling = ref.watch(callSignalingServiceProvider);
  return PushNotificationService(signaling);
});

class PushNotificationService {
  // ignore: unused_field
  final CallSignalingService _signaling;
  final DioClient _dioClient = DioClient.instance;
  bool _initialized = false;
  StreamSubscription<String>? _registeredSub;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onOpenedSub;

  PushNotificationService(this._signaling);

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

      // 2. Request OS notification permissions
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (kDebugMode) {
        debugPrint(
          '[Push] Authorization status: ${settings.authorizationStatus}',
        );
      }

      // 3. Generate/fetch the actual FCM Registration Token (used by Odoo / Firebase Admin SDK)
      // Note: In firebase_messaging 17.x, `register()`/`onRegistered` emits a 22-char
      // Firebase Installation ID (FID), whereas standard Odoo FCM backends require
      // the classic FCM registration token from `getToken()` / `onTokenRefresh`.
      if (Platform.isIOS) {
        try {
          final apnsToken = await messaging.getAPNSToken();
          if (kDebugMode) {
            debugPrint(
              '[FCM] iOS APNs Token: ${apnsToken != null ? "RECEIVED (${apnsToken.length} chars)" : "NULL (simulator or APNs not ready)"}',
            );
          }
        } catch (e) {
          if (kDebugMode) debugPrint('[FCM] getAPNSToken error: $e');
        }
      }

      await fetchAndSyncFcmToken();

      // Listen for future FCM token rotations
      await _registeredSub?.cancel();
      // ignore: deprecated_member_use
      _registeredSub = messaging.onTokenRefresh.listen((newToken) async {
        if (newToken.isEmpty) return;
        if (kDebugMode) {
          debugPrint('==================================================');
          debugPrint('[FCM] Token Refreshed: $newToken');
          debugPrint('==================================================');
        }
        await StorageService.instance.saveFcmToken(newToken);
        await saveFcmTokenToDatabase(newToken);
      });

      // 4. Handle Foreground FCM Messages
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
        final cleanGroup = NotificationService.cleanGroupName(data['group_name']);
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

      // 6. Handle Terminated Launch Tap
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        NotificationService.handleNotificationPayload(initialMessage.data);
      }

      _initialized = true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Push] Error initializing PushNotificationService: $e');
      }
    }
  }

  /// Explicitly fetch/generate the current FCM registration token, log it in
  /// debug mode, persist it locally, and sync it to Odoo if logged in.
  Future<String?> fetchAndSyncFcmToken() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        if (kDebugMode) {
          debugPrint('[FCM] WARNING: FirebaseMessaging.getToken() returned NULL/empty!');
        }
        return null;
      }

      if (kDebugMode) {
        debugPrint('==================================================');
        debugPrint('[FCM] Generated FCM Token (${token.length} chars):');
        debugPrint('[FCM] $token');
        debugPrint('==================================================');
      }

      await StorageService.instance.saveFcmToken(token);
      await saveFcmTokenToDatabase(token);
      return token;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FCM] ERROR generating FCM token: $e');
      }
      return null;
    }
  }

  /// Sync FCM token to Odoo backend (`/api/save_fcm_token`) when logged in.
  Future<bool> saveFcmTokenToDatabase(String token) async {
    try {
      final isLoggedIn = await StorageService.instance.isLoggedIn();
      if (!isLoggedIn) {
        if (kDebugMode) {
          debugPrint(
            '[FCM] User not logged in yet — token saved locally and will sync immediately after login.',
          );
        }
        return false;
      }

      final endpoint = '${ApiConstants.baseUrl}${ApiConstants.saveFcmToken}';
      if (kDebugMode) {
        debugPrint('[FCM] Sending FCM token to: POST $endpoint');
      }

      final response = await _dioClient.post(
        ApiConstants.saveFcmToken,
        data: {'fcm_token': token},
      );

      if (kDebugMode) {
        debugPrint(
          '[FCM] POST /api/save_fcm_token -> HTTP ${response.statusCode} | response: ${response.data}',
        );
      }

      if (response.statusCode == 200) {
        final data = response.data;
        if (data is Map &&
            (data['success'] == true || data['status'] == 'success')) {
          if (kDebugMode) {
            debugPrint('[FCM] Token synced to Odoo backend successfully.');
          }
          return true;
        }
      }
      if (kDebugMode) {
        debugPrint(
          '[FCM] Backend did not confirm success (HTTP ${response.statusCode}).',
        );
      }
      return false;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FCM] Could not sync token to backend: $e');
      }
      return false;
    }
  }
}
