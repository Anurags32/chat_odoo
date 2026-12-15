import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../features/chat/domain/models/channel_model.dart';
import '../entitlements/premium_entitlement.dart';
import '../network/api_constants.dart';
import '../router/app_router.dart';
import '../storage/storage_service.dart';

/// Result of a direct-reply HTTP submission (used for logging & testing).
enum DirectReplyResult {
  sent,
  queuedOffline,
  sessionExpired,
  duplicateIgnored,
  invalidPayload,
  failed,
}

/// Top-level entry point for background notification responses (Android RemoteInput
/// & iOS UNTextInputNotificationAction when app is in background or terminated).
@pragma('vm:entry-point')
Future<void> notificationTapBackground(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  await StorageService.reloadForBackgroundIsolate();

  if (kDebugMode) {
    debugPrint(
      '[QuickReply] Background action received -> actionId=${response.actionId}, id=${response.id}, hasInput=${response.input?.isNotEmpty == true}',
    );
  }

  // Hydrate server URL & database from saved storage in background isolate
  final savedServer = await StorageService.instance.getServerUrl();
  final savedDb = await StorageService.instance.getDatabase();
  if (savedServer != null || savedDb != null) {
    ApiConstants.updateConfig(serverUrl: savedServer, database: savedDb);
  }

  await NotificationService.instance.initialize(
    requestPermissions: false,
    isBackgroundIsolate: true,
  );

  if (response.actionId == NotificationService.actionReply) {
    final replyText = response.input?.trim();
    if (replyText != null && replyText.isNotEmpty) {
      final result = await NotificationService.sendDirectReply(
        payloadStr: response.payload,
        replyText: replyText,
        notificationId: response.id ?? 0,
      );
      if (kDebugMode) {
        debugPrint('[QuickReply] Result: $result');
      }
    }
  } else if (response.actionId == NotificationService.actionMarkRead) {
    await NotificationService.handleMarkAsReadAction(
      payloadStr: response.payload,
      notificationId: response.id,
    );
  }
}

/// WhatsApp-style Notification Service handling:
/// - Per-conversation grouped `MessagingStyle` notifications (Android) & `threadIdentifier` (iOS)
/// - Foreground active-chat suppression & cross-isolate message deduplication
/// - Background/terminated Direct Quick Reply with secure Keychain/Keystore auth,
///   automatic 401 token refresh, idempotency guard, and offline retry queue
/// - Real Odoo Mark-as-Read sync from notification actions
/// - Clean MethodChannel bridge to native Android/iOS notification helpers
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const MethodChannel _nativeChannel = MethodChannel(
    'com.example.nspl_odoo/notifications',
  );

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static const String chatChannelId = 'chat_messages';
  static const String chatChannelName = 'Chat Messages';
  static const String chatChannelDescription =
      'Notifications for direct and group chat messages';
  static const String chatGroupKey = 'com.example.nspl_odoo.CHAT_MESSAGES';
  static const int chatSummaryNotificationId = 999000;

  static const String callChannelId = 'incoming_calls';
  static const String callChannelName = 'Incoming Calls';
  static const String callChannelDescription =
      'Notifications for incoming audio and video calls';

  static const String actionReply = 'reply_action';
  static const String actionMarkRead = 'mark_read_action';

  bool _isInitialized = false;
  int? _activeChannelId;

  // In-memory idempotency guard against rapid duplicate RemoteInput deliveries
  static final Map<String, DateTime> _recentReplyFingerprints = {};

  // Broadcasts confirmed Quick Reply messages to any active ChatNotifier /
  // GroupMessagesNotifier in the same isolate so they render immediately on
  // the right side (`isMe: true`) without waiting on or clashing with Bus echoes.
  static final StreamController<ChatMessageModel> _directReplySentController =
      StreamController<ChatMessageModel>.broadcast();
  static Stream<ChatMessageModel> get onDirectReplySent =>
      _directReplySentController.stream;

  int? get activeChannelId => _activeChannelId;

  void setActiveChannelId(int? channelId) {
    _activeChannelId = channelId;
  }

  /// Deterministic per-conversation notification ID so messages in the same chat
  /// group and update together rather than spawning separate stacked trays.
  static int channelNotificationId(int? channelId, {String? fallbackKey}) {
    if (channelId != null && channelId > 0) {
      return 100000 + (channelId % 800000);
    }
    final hash = (fallbackKey ?? 'chat').hashCode.abs() % 800000;
    return 100000 + hash;
  }

  /// Safely determine whether a notification payload represents a group chat.
  /// Avoids false positives when backend includes `"group_name": ""` or `"is_group": "false"`.
  static bool isGroupPayload(Map<String, dynamic> data) {
    final rawFlag = data['is_group'];
    if (rawFlag == false) return false;
    final flagStr = rawFlag?.toString().trim().toLowerCase();
    if (flagStr == 'false' || flagStr == '0') return false;
    if (rawFlag == true || flagStr == 'true' || flagStr == '1') return true;

    final type = (data['type'] ?? data['channel_type'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (type == 'group' || type == 'channel') return true;

    final groupName = cleanGroupName(data['group_name']);
    return groupName != null;
  }

  /// Return non-empty group name or `null` for blank / `"false"` / `"null"` markers.
  static String? cleanGroupName(dynamic raw) {
    if (raw == null || raw == false) return null;
    final s = raw.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'false' || s.toLowerCase() == 'null') {
      return null;
    }
    return s;
  }

  /// Initialize local notifications plugin, channels, and iOS/Android action categories.
  Future<void> initialize({
    void Function(NotificationResponse response)? onNotificationTap,
    bool requestPermissions = true,
    bool isBackgroundIsolate = false,
  }) async {
    if (_isInitialized) return;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );

    final darwinNotificationCategories = <DarwinNotificationCategory>[
      DarwinNotificationCategory(
        chatChannelId,
        actions: <DarwinNotificationAction>[
          DarwinNotificationAction.text(
            actionReply,
            'Reply',
            buttonTitle: 'Send',
            placeholder: 'Type a message...',
          ),
          DarwinNotificationAction.plain(
            actionMarkRead,
            'Mark as read',
            options: const <DarwinNotificationActionOption>{},
          ),
        ],
        options: <DarwinNotificationCategoryOption>{
          DarwinNotificationCategoryOption.hiddenPreviewShowTitle,
        },
      ),
    ];

    final darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: requestPermissions,
      requestBadgePermission: requestPermissions,
      requestSoundPermission: requestPermissions,
      notificationCategories: darwinNotificationCategories,
    );

    final initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _notificationsPlugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (response) async {
        if (response.actionId == actionReply) {
          final replyText = response.input?.trim();
          if (replyText != null && replyText.isNotEmpty) {
            await sendDirectReply(
              payloadStr: response.payload,
              replyText: replyText,
              notificationId: response.id ?? 0,
            );
            return;
          }
        } else if (response.actionId == actionMarkRead) {
          await handleMarkAsReadAction(
            payloadStr: response.payload,
            notificationId: response.id,
          );
          return;
        }

        if (onNotificationTap != null) {
          onNotificationTap(response);
        } else {
          _handleNotificationTap(response);
        }
      },
      onDidReceiveBackgroundNotificationResponse: isBackgroundIsolate
          ? null
          : notificationTapBackground,
    );

    final androidPlugin = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(
        const AndroidNotificationChannel(
          chatChannelId,
          chatChannelName,
          description: chatChannelDescription,
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );

      await androidPlugin.createNotificationChannel(
        const AndroidNotificationChannel(
          callChannelId,
          callChannelName,
          description: callChannelDescription,
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );

      if (requestPermissions) {
        await androidPlugin.requestNotificationsPermission();
      }
    }

    _isInitialized = true;
  }

  /// Query native Android/iOS notification capabilities & permission state via platform channel.
  Future<Map<String, dynamic>> getNativeCapabilities() async {
    try {
      final result = await _nativeChannel.invokeMapMethod<String, dynamic>(
        'getNotificationCapabilities',
      );
      return result ?? const {};
    } catch (_) {
      return const {};
    }
  }

  /// Request OS notification permissions explicitly (e.g. from Settings/Profile).
  Future<bool> requestPermissions() async {
    try {
      if (Platform.isAndroid) {
        final androidPlugin = _notificationsPlugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        return await androidPlugin?.requestNotificationsPermission() ?? false;
      } else if (Platform.isIOS) {
        final iosPlugin = _notificationsPlugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >();
        return await iosPlugin?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
    } catch (_) {}
    return false;
  }

  /// Display a WhatsApp-style grouped Notification with MessagingStyle history & Quick Reply.
  Future<void> showChatNotification({
    required int id,
    required String title,
    required String body,
    Map<String, dynamic>? payload,
    String? avatarBase64,
    String? groupName,
    int unreadCount = 1,
    String? dedupKey,
    bool isSelfReplyUpdate = false,
  }) async {
    if (!_isInitialized) {
      await initialize(requestPermissions: false);
    }

    final rawChannelId = payload?['channel_id'] ?? payload?['channelId'];
    final channelId = int.tryParse(rawChannelId?.toString() ?? '');

    // Suppress notification if user is currently viewing this exact conversation
    if (!isSelfReplyUpdate &&
        channelId != null &&
        channelId > 0 &&
        _activeChannelId == channelId) {
      return;
    }

    // Deduplicate identical message pushes across foreground/background isolates
    if (!isSelfReplyUpdate && dedupKey != null && dedupKey.isNotEmpty) {
      final alreadyShown = await StorageService.instance.wasMessageNotified(
        dedupKey,
      );
      if (alreadyShown) return;
      await StorageService.instance.markMessageNotified(dedupKey);
    }

    final effectiveId = channelId != null && channelId > 0
        ? channelNotificationId(channelId, fallbackKey: title)
        : id;

    // Append message to per-channel conversation history for MessagingStyle
    List<Map<String, dynamic>> history = [];
    if (channelId != null && channelId > 0) {
      history = await StorageService.instance.appendNotificationHistory(
        channelId,
        sender: isSelfReplyUpdate ? 'You' : title,
        text: body,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        isMe: isSelfReplyUpdate,
      );
    }

    ByteArrayAndroidBitmap? largeIconBitmap;
    ByteArrayAndroidIcon? personIcon;
    if (avatarBase64 != null &&
        avatarBase64.isNotEmpty &&
        avatarBase64 != 'false') {
      try {
        final cleanBase64 = avatarBase64.contains(',')
            ? avatarBase64.split(',').last
            : avatarBase64;
        largeIconBitmap = ByteArrayAndroidBitmap.fromBase64String(cleanBase64);
        personIcon = ByteArrayAndroidIcon.fromBase64String(cleanBase64);
      } catch (_) {}
    }

    const mePerson = Person(name: 'You', key: 'me');
    final senderPerson = Person(
      name: title,
      key: payload?['partner_id']?.toString() ?? title,
      icon: personIcon,
    );

    final styleMessages = history.isNotEmpty
        ? history.map((item) {
            final isMeMsg = item['is_me'] == true;
            final ts = DateTime.fromMillisecondsSinceEpoch(
              (item['timestamp'] is int)
                  ? item['timestamp'] as int
                  : DateTime.now().millisecondsSinceEpoch,
            );
            final person = isMeMsg
                ? mePerson
                : Person(
                    name: item['sender']?.toString() ?? title,
                    key: item['sender']?.toString() ?? title,
                    icon: item['sender'] == title ? personIcon : null,
                  );
            return Message(item['text']?.toString() ?? '', ts, person);
          }).toList()
        : [Message(body, DateTime.now(), isSelfReplyUpdate ? mePerson : senderPerson)];

    final messagingStyle = MessagingStyleInformation(
      mePerson,
      conversationTitle: groupName,
      groupConversation: groupName != null && groupName.isNotEmpty,
      messages: styleMessages,
    );

    final androidActions = <AndroidNotificationAction>[
      const AndroidNotificationAction(
        actionReply,
        'Reply',
        inputs: [AndroidNotificationActionInput(label: 'Type a message...')],
        allowGeneratedReplies: true,
        showsUserInterface: false,
      ),
      const AndroidNotificationAction(
        actionMarkRead,
        'Mark as read',
        showsUserInterface: false,
        cancelNotification: true,
      ),
    ];

    final androidDetails = AndroidNotificationDetails(
      chatChannelId,
      chatChannelName,
      channelDescription: chatChannelDescription,
      importance: Importance.max,
      priority: Priority.high,
      showWhen: true,
      playSound: !isSelfReplyUpdate,
      enableVibration: !isSelfReplyUpdate,
      onlyAlertOnce: isSelfReplyUpdate,
      category: AndroidNotificationCategory.message,
      styleInformation: messagingStyle,
      largeIcon: largeIconBitmap,
      actions: androidActions,
      number: history.isNotEmpty ? history.length : unreadCount,
      groupKey: chatGroupKey,
    );

    final darwinDetails = DarwinNotificationDetails(
      presentAlert: !isSelfReplyUpdate,
      presentBadge: true,
      presentSound: !isSelfReplyUpdate,
      categoryIdentifier: chatChannelId,
      threadIdentifier: channelId != null && channelId > 0
          ? 'channel_$channelId'
          : 'chat_${title.hashCode}',
      interruptionLevel: InterruptionLevel.active,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    final displayTitle = (groupName != null && groupName.isNotEmpty)
        ? '$title • $groupName'
        : title;

    await _notificationsPlugin.show(
      id: effectiveId,
      title: displayTitle,
      body: body,
      notificationDetails: notificationDetails,
      payload: payload != null ? jsonEncode(payload) : null,
    );

    // Post/refresh Android Group Summary so multiple chats collapse neatly
    if (Platform.isAndroid && !isSelfReplyUpdate) {
      await _showAndroidGroupSummary();
    }
  }

  Future<void> _showAndroidGroupSummary() async {
    try {
      const summaryDetails = NotificationDetails(
        android: AndroidNotificationDetails(
          chatChannelId,
          chatChannelName,
          channelDescription: chatChannelDescription,
          importance: Importance.low,
          priority: Priority.low,
          groupKey: chatGroupKey,
          setAsGroupSummary: true,
          groupAlertBehavior: GroupAlertBehavior.children,
          styleInformation: InboxStyleInformation(
            [],
            contentTitle: 'New messages',
            summaryText: 'Virupaksh IT Solution',
          ),
        ),
      );
      await _notificationsPlugin.show(
        id: chatSummaryNotificationId,
        title: 'Virupaksh IT Solution',
        body: 'New chat messages',
        notificationDetails: summaryDetails,
      );
    } catch (_) {}
  }

  /// Display a high-priority Call Notification
  Future<void> showCallNotification({
    required int id,
    required String title,
    required String body,
    Map<String, dynamic>? payload,
  }) async {
    if (!_isInitialized) {
      await initialize(requestPermissions: false);
    }

    const androidDetails = AndroidNotificationDetails(
      callChannelId,
      callChannelName,
      channelDescription: callChannelDescription,
      importance: Importance.max,
      priority: Priority.max,
      fullScreenIntent: true,
      category: AndroidNotificationCategory.call,
      playSound: true,
      enableVibration: true,
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );

    const notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    await _notificationsPlugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: notificationDetails,
      payload: payload != null ? jsonEncode(payload) : null,
    );
  }

  /// Clear notifications and conversation history for a specific channel when opened/read.
  Future<void> clearChannelNotifications(int channelId) async {
    if (channelId <= 0) return;
    await StorageService.instance.clearNotificationHistory(channelId);
    await cancel(channelNotificationId(channelId));
    try {
      await _nativeChannel.invokeMethod('cancelGroupSummaryIfEmpty');
    } catch (_) {}
  }

  /// Mark channel as read from notification action (foreground or background isolate).
  static Future<void> handleMarkAsReadAction({
    required String? payloadStr,
    int? notificationId,
  }) async {
    if (notificationId != null) {
      await instance.cancel(notificationId);
    }
    if (payloadStr == null || payloadStr.isEmpty) return;
    try {
      final payload = jsonDecode(payloadStr) as Map<String, dynamic>;
      final channelId = int.tryParse(
        (payload['channel_id'] ?? payload['channelId'])?.toString() ?? '',
      );
      final messageId = int.tryParse(
        (payload['message_id'] ?? payload['id'])?.toString() ?? '',
      );
      if (channelId == null || channelId <= 0) return;

      await StorageService.instance.clearNotificationHistory(channelId);
      await instance.cancel(channelNotificationId(channelId));

      final serverUrl =
          await StorageService.instance.getServerUrl() ?? ApiConstants.serverUrl;
      final sessionCookie = await StorageService.instance.getSessionCookie();
      if (sessionCookie != null &&
          sessionCookie.isNotEmpty &&
          messageId != null &&
          messageId > 0) {
        await _postJson(
          url: '${ApiConstants.normalizeServerUrl(serverUrl)}/discuss/channel/mark_as_read',
          body: {
            'jsonrpc': '2.0',
            'params': {
              'channel_id': channelId,
              'last_message_id': messageId,
              'sync': true,
            },
          },
          sessionCookie: sessionCookie,
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[NotificationService] Mark as read error: $e');
      }
    }
  }

  /// Send direct inline Quick Reply to Odoo backend from foreground OR background/terminated isolate.
  ///
  /// Handles:
  /// - Duplicate submission prevention (10s fingerprint window)
  /// - Secure Keychain/Keystore token & session cookie retrieval
  /// - Silent 401/403 token refresh + single retry
  /// - Offline / network failure queuing (auto-flushed on reconnect)
  /// - Conversation history + local chat cache synchronization
  static Future<DirectReplyResult> sendDirectReply({
    required String? payloadStr,
    required String replyText,
    required int notificationId,
  }) async {
    final trimmedReply = replyText.trim();
    if (payloadStr == null || payloadStr.isEmpty || trimmedReply.isEmpty) {
      return DirectReplyResult.invalidPayload;
    }

    try {
      final payload = jsonDecode(payloadStr) as Map<String, dynamic>;
      final rawChannelId =
          payload['channel_id'] ?? payload['channelId'] ?? payload['res_id'];
      final channelId = int.tryParse(rawChannelId?.toString() ?? '');
      final isGroup = isGroupPayload(payload);
      final senderName =
          (payload['sender_name'] ??
                  payload['name'] ??
                  payload['title'] ??
                  'Chat')
              .toString();
      final groupName = cleanGroupName(payload['group_name']);

      if (kDebugMode) {
        debugPrint(
          '[QuickReply] Parsed payload -> channelId=$channelId, isGroup=$isGroup, sender=$senderName',
        );
      }

      if (channelId == null || channelId <= 0) {
        if (kDebugMode) {
          debugPrint('[QuickReply] Aborted: missing/invalid channel_id in payload.');
        }
        return DirectReplyResult.invalidPayload;
      }

      // 1. Idempotency / duplicate submission guard (10s window)
      final fingerprint = '$channelId::$trimmedReply';
      final now = DateTime.now();
      _recentReplyFingerprints.removeWhere(
        (_, ts) => now.difference(ts) > const Duration(seconds: 10),
      );
      if (_recentReplyFingerprints.containsKey(fingerprint)) {
        return DirectReplyResult.duplicateIgnored;
      }
      _recentReplyFingerprints[fingerprint] = now;

      // 2. Load server URL & secure credentials
      final storage = StorageService.instance;
      final rawServerUrl = await storage.getServerUrl();
      final serverUrl = ApiConstants.normalizeServerUrl(
        (rawServerUrl != null && rawServerUrl.isNotEmpty)
            ? rawServerUrl
            : ApiConstants.serverUrl,
      );
      var token = await storage.getToken();
      var sessionCookie = await storage.getSessionCookie();

      if ((token == null || token.isEmpty) &&
          (sessionCookie == null || sessionCookie.isEmpty)) {
        await _showReplyStatusUpdate(
          notificationId: channelNotificationId(channelId, fallbackKey: senderName),
          title: senderName,
          groupName: groupName,
          body: 'Session expired — tap to sign in and reply',
          payload: payload,
        );
        return DirectReplyResult.sessionExpired;
      }

      final endpoint = isGroup
          ? '$serverUrl/api/chat/group/send'
          : '$serverUrl/api/chat/send';

      final requestBody = {'channel_id': channelId, 'body': trimmedReply};
      if (kDebugMode) {
        debugPrint('[QuickReply] Sending -> POST $endpoint (channel=$channelId)');
      }

      // 3. Submit reply to Odoo backend
      int statusCode;
      Map<String, dynamic>? responseJson;
      try {
        final result = await _postJson(
          url: endpoint,
          body: requestBody,
          token: token,
          sessionCookie: sessionCookie,
        );
        statusCode = result.statusCode;
        responseJson = result.json;
        if (kDebugMode) {
          debugPrint(
            '[QuickReply] Response -> HTTP $statusCode | body=$responseJson',
          );
        }
      } on SocketException catch (e) {
        if (kDebugMode) {
          debugPrint('[QuickReply] Offline/SocketException: $e');
        }
        await _queueOfflineReply(
          channelId: channelId,
          body: trimmedReply,
          isGroup: isGroup,
          senderName: senderName,
          groupName: groupName,
          payload: payload,
        );
        return DirectReplyResult.queuedOffline;
      } on TimeoutException {
        await _queueOfflineReply(
          channelId: channelId,
          body: trimmedReply,
          isGroup: isGroup,
          senderName: senderName,
          groupName: groupName,
          payload: payload,
        );
        return DirectReplyResult.queuedOffline;
      }

      // 4. Handle session expiration (401/403) with single silent re-auth attempt
      if (statusCode == 401 || statusCode == 403) {
        final refreshed = await _attemptBackgroundRefresh(serverUrl);
        if (refreshed) {
          token = await storage.getToken();
          sessionCookie = await storage.getSessionCookie();
          final retry = await _postJson(
            url: endpoint,
            body: requestBody,
            token: token,
            sessionCookie: sessionCookie,
          );
          statusCode = retry.statusCode;
          responseJson = retry.json;
        }
      }

      if (statusCode == 200 && responseJson?['success'] != false) {
        // 5. Sync locally cached chat history so opening the chat shows the reply immediately
        await _syncSentReplyToLocalCache(
          channelId: channelId,
          partnerId: int.tryParse(
            (payload['partner_id'] ?? payload['sender_id'])?.toString() ?? '',
          ),
          isGroup: isGroup,
          body: trimmedReply,
          serverJson: responseJson,
        );

        // 6. Update grouped notification with the user's own reply (clears Android spinner)
        try {
          await instance.showChatNotification(
            id: channelNotificationId(channelId, fallbackKey: senderName),
            title: senderName,
            body: trimmedReply,
            payload: payload,
            groupName: groupName,
            isSelfReplyUpdate: true,
          );
        } catch (_) {}
        return DirectReplyResult.sent;
      }

      if (statusCode == 401 || statusCode == 403) {
        await _showReplyStatusUpdate(
          notificationId: channelNotificationId(channelId, fallbackKey: senderName),
          title: senderName,
          groupName: groupName,
          body: 'Session expired — tap to sign in and reply',
          payload: payload,
        );
        return DirectReplyResult.sessionExpired;
      }

      await _queueOfflineReply(
        channelId: channelId,
        body: trimmedReply,
        isGroup: isGroup,
        senderName: senderName,
        groupName: groupName,
        payload: payload,
      );
      return DirectReplyResult.queuedOffline;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[NotificationService] sendDirectReply error: $e');
      }
      return DirectReplyResult.failed;
    }
  }

  static Future<void> _queueOfflineReply({
    required int channelId,
    required String body,
    required bool isGroup,
    required String senderName,
    String? groupName,
    required Map<String, dynamic> payload,
  }) async {
    await StorageService.instance.enqueuePendingReply({
      'client_id': 'qr_${channelId}_${DateTime.now().millisecondsSinceEpoch}',
      'channel_id': channelId,
      'body': body,
      'is_group': isGroup,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await _showReplyStatusUpdate(
      notificationId: channelNotificationId(channelId, fallbackKey: senderName),
      title: senderName,
      groupName: groupName,
      body: 'Queued (offline) — will send when connected: $body',
      payload: payload,
    );
  }

  static Future<void> _showReplyStatusUpdate({
    required int notificationId,
    required String title,
    String? groupName,
    required String body,
    required Map<String, dynamic> payload,
  }) async {
    try {
      await instance.showChatNotification(
        id: notificationId,
        title: title,
        body: body,
        payload: payload,
        groupName: groupName,
        isSelfReplyUpdate: true,
      );
    } catch (_) {}
  }

  static Future<bool> _attemptBackgroundRefresh(String serverUrl) async {
    try {
      final storage = StorageService.instance;
      final login = await storage.getSavedLogin();
      final password = await storage.getSavedPassword();
      final db = await storage.getDatabase() ?? ApiConstants.database;
      if (login == null ||
          login.isEmpty ||
          password == null ||
          password.isEmpty) {
        return false;
      }

      final loginResp = await _postJson(
        url: '$serverUrl/api/login',
        body: {'login': login, 'password': password},
      );
      if (loginResp.statusCode == 200 && loginResp.json?['result'] is Map) {
        final result = (loginResp.json!['result'] as Map).cast<String, dynamic>();
        final newToken = result['session_token']?.toString();
        if (newToken != null && newToken.isNotEmpty) {
          await storage.saveToken(newToken);
          // Also renew Odoo session_id cookie
          final sessResp = await _postJson(
            url: '$serverUrl/web/session/authenticate',
            body: {
              'jsonrpc': '2.0',
              'params': {'db': db, 'login': login, 'password': password},
            },
          );
          final sid = sessResp.sessionCookie ??
              (sessResp.json?['result'] is Map
                  ? sessResp.json!['result']['session_id']?.toString()
                  : null);
          if (sid != null && sid.isNotEmpty) {
            await storage.saveSessionCookie(sid);
          }
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  static Future<void> _syncSentReplyToLocalCache({
    required int channelId,
    int? partnerId,
    required bool isGroup,
    required String body,
    Map<String, dynamic>? serverJson,
  }) async {
    try {
      final storage = StorageService.instance;
      var myPartnerId = await storage.getPartnerId() ?? 0;
      final myName = await storage.getUserName() ?? 'You';

      // Extract authoritative server message ID & author partner ID when present
      final serverMsgMap = serverJson?['message'] is Map
          ? (serverJson!['message'] as Map).cast<String, dynamic>()
          : null;
      final msgId = (serverJson?['message_id'] is int)
          ? serverJson!['message_id'] as int
          : (serverMsgMap?['id'] is int
                ? serverMsgMap!['id'] as int
                : DateTime.now().millisecondsSinceEpoch);

      if (myPartnerId <= 0 && serverMsgMap?['author'] is Map) {
        final rawAuthorId = serverMsgMap!['author']['id'];
        final parsedAuthorId = rawAuthorId is int
            ? rawAuthorId
            : int.tryParse(rawAuthorId?.toString() ?? '');
        if (parsedAuthorId != null && parsedAuthorId > 0) {
          myPartnerId = parsedAuthorId;
          await storage.savePartnerId(myPartnerId);
        }
      }

      // Resolve target direct-chat partnerId from cached contacts when FCM
      // payload only supplied channel_id.
      var resolvedPartnerId = partnerId;
      if (!isGroup && (resolvedPartnerId == null || resolvedPartnerId <= 0)) {
        final contacts = await storage.getCachedContacts();
        if (contacts != null) {
          for (final item in contacts) {
            if (item is Map) {
              final cChId = int.tryParse(item['channel_id']?.toString() ?? '');
              final cPid = int.tryParse(item['partner_id']?.toString() ?? '');
              if (cChId == channelId && cPid != null && cPid > 0) {
                resolvedPartnerId = cPid;
                break;
              }
            }
          }
        }
      }

      final msg = ChatMessageModel(
        id: msgId,
        body: body,
        date:
            serverMsgMap?['date']?.toString() ??
            DateTime.now().toUtc().toIso8601String(),
        channelId: channelId,
        author: MessageAuthor(id: myPartnerId, name: myName),
        isMe: true,
        deliveryStatus: 'sent',
      );

      if (!_directReplySentController.isClosed) {
        _directReplySentController.add(msg);
      }

      if (isGroup) {
        final existing = await storage.getCachedGroupMessages(channelId) ?? [];
        final idx = existing.indexWhere(
          (m) => m is Map && m['id'] == msg.id,
        );
        if (idx != -1) {
          existing[idx] = msg.toJson();
        } else {
          existing.add(msg.toJson());
        }
        await storage.cacheGroupMessages(channelId, existing);
      } else if (resolvedPartnerId != null && resolvedPartnerId > 0) {
        final existing = await storage.getCachedMessages(resolvedPartnerId) ?? [];
        final idx = existing.indexWhere(
          (m) => m is Map && m['id'] == msg.id,
        );
        if (idx != -1) {
          existing[idx] = msg.toJson();
        } else {
          existing.add(msg.toJson());
        }
        await storage.cacheMessages(resolvedPartnerId, existing);
      }
    } catch (_) {}
  }

  static Future<_RawHttpResult> _postJson({
    required String url,
    required Map<String, dynamic> body,
    String? token,
    String? sessionCookie,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client
          .postUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      request.headers.set('Content-Type', 'application/json');
      request.headers.set('Accept', 'application/json');
      request.headers.set('ngrok-skip-browser-warning', 'true');
      if (token != null && token.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer $token');
      }
      if (sessionCookie != null && sessionCookie.isNotEmpty) {
        request.headers.set('Cookie', 'session_id=$sessionCookie');
      }
      request.add(utf8.encode(jsonEncode(body)));

      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final rawText = await response.transform(utf8.decoder).join();
      Map<String, dynamic>? parsed;
      try {
        final decoded = jsonDecode(rawText);
        if (decoded is Map) parsed = decoded.cast<String, dynamic>();
      } catch (_) {}

      String? extractedCookie;
      for (final c in response.cookies) {
        if (c.name == 'session_id' && c.value.isNotEmpty) {
          extractedCookie = c.value;
          break;
        }
      }

      return _RawHttpResult(
        statusCode: response.statusCode,
        json: parsed,
        sessionCookie: extractedCookie,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Cancel notification by ID
  Future<void> cancel(int id) async {
    await _notificationsPlugin.cancel(id: id);
  }

  /// Cancel all active notifications & clear badge
  Future<void> cancelAll() async {
    await _notificationsPlugin.cancelAll();
    try {
      await _nativeChannel.invokeMethod('clearBadge');
    } catch (_) {}
  }

  static void _handleNotificationTap(NotificationResponse response) {
    final payloadStr = response.payload;
    if (payloadStr == null || payloadStr.isEmpty) return;

    try {
      final payload = jsonDecode(payloadStr) as Map<String, dynamic>;
      handleNotificationPayload(payload);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[NotificationService] Error handling payload: $e');
      }
    }
  }

  /// Deep link navigation directly into the target chat or call screen (requires active login).
  static Future<void> handleNotificationPayload(
    Map<String, dynamic> data,
  ) async {
    final loggedIn = await StorageService.instance.isLoggedIn();
    if (!loggedIn) {
      AppRouter.router.go(AppRouter.login);
      return;
    }

    final type = (data['type'] ?? data['action'] ?? '')
        .toString()
        .toLowerCase();

    if (type == 'call' || type == 'incoming' || type == 'webrtc_call') {
      if (!PremiumEntitlementService.instance.canReceiveCalls) {
        AppRouter.router.go(AppRouter.home);
        return;
      }
      final callTypeStr = (data['call_type'] ?? 'audio')
          .toString()
          .toLowerCase();
      if (callTypeStr == 'video') {
        AppRouter.router.push(AppRouter.videoCall, extra: data);
      } else {
        AppRouter.router.push(AppRouter.audioCall, extra: data);
      }
      return;
    }

    final isGroup = isGroupPayload(data);

    if (isGroup) {
      AppRouter.router.push(AppRouter.groupChat, extra: data);
      return;
    }

    final channelId = data['channel_id'] ?? data['channelId'];
    final partnerId =
        data['partner_id'] ?? data['partnerId'] ?? data['sender_id'];
    if (channelId != null || partnerId != null) {
      AppRouter.router.push(AppRouter.chat, extra: data);
      return;
    }

    AppRouter.router.go(AppRouter.home);
  }

  /// Check if the app was cold-booted by tapping a notification while terminated.
  Future<void> checkAppLaunchNotification() async {
    final launchDetails = await _notificationsPlugin
        .getNotificationAppLaunchDetails();
    if (launchDetails != null && launchDetails.didNotificationLaunchApp) {
      final payloadStr = launchDetails.notificationResponse?.payload;
      if (payloadStr != null && payloadStr.isNotEmpty) {
        try {
          final payload = jsonDecode(payloadStr) as Map<String, dynamic>;
          Future.delayed(const Duration(milliseconds: 500), () {
            handleNotificationPayload(payload);
          });
        } catch (e) {
          if (kDebugMode) {
            debugPrint('[NotificationService] Cold launch payload error: $e');
          }
        }
      }
    }
  }
}

class _RawHttpResult {
  final int statusCode;
  final Map<String, dynamic>? json;
  final String? sessionCookie;

  const _RawHttpResult({
    required this.statusCode,
    this.json,
    this.sessionCookie,
  });
}
