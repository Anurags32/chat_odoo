import '../../config.dart';
import 'attachment_url_builder.dart';
import 'dio_client.dart';

class ApiConstants {
  // Dynamic server and database initialized from environment defaults
  static String _serverUrl = CallConfig.defaultBaseUrl;
  static String _database = CallConfig.defaultDb;

  static String get serverUrl => _serverUrl;
  static String get database => _database;

  static String get baseUrl => '$_serverUrl/api';

  static const String wsVersion = '18.0-7';

  // WebSocket URL (Must use wss:// or ws:// scheme with Odoo 18 version query param)
  static String get wsUrl {
    final url = '$_serverUrl/websocket?version=$wsVersion';
    if (url.startsWith('https://')) {
      return url.replaceFirst('https://', 'wss://');
    } else if (url.startsWith('http://')) {
      return url.replaceFirst('http://', 'ws://');
    }
    return url;
  }

  static String get wsOrigin => _serverUrl;

  // ── Standard Odoo 18 Session & Discuss Endpoints ─────────────────────────
  static String get sessionAuthenticate =>
      '$_serverUrl/web/session/authenticate';
  static String get sessionInfo => '$_serverUrl/web/session/get_session_info';
  static String get sessionDestroy => '$_serverUrl/web/session/destroy';
  static String get databaseList => '$_serverUrl/web/database/list';
  static String get webrtcPingChannel => '$_serverUrl/discuss/channel/ping';

  /// Standard Odoo 18 Discuss JSON-RPC endpoints (authenticated via session_id)
  static String get discussNotifyTyping =>
      '$_serverUrl/discuss/channel/notify_typing';
  static String get discussMarkAsRead =>
      '$_serverUrl/discuss/channel/mark_as_read';
  static String get discussSetLastSeen =>
      '$_serverUrl/discuss/channel/set_last_seen_message';
  static String get discussChannelMessages =>
      '$_serverUrl/discuss/channel/messages';
  static String get discussSetMessagePin =>
      '$_serverUrl/discuss/channel/set_message_pin';
  static String get discussChannelMute => '$_serverUrl/discuss/channel/mute';
  static String get discussChannelFold => '$_serverUrl/discuss/channel/fold';
  static String get discussAddMembers =>
      '$_serverUrl/web/dataset/call_kw/discuss.channel/add_members';
  static String get mailMessageReaction => '$_serverUrl/mail/message/reaction';
  static String get mailMessageUpdateContent =>
      '$_serverUrl/mail/message/update_content';
  static String get mailMessagePost => '$_serverUrl/mail/message/post';
  static String get mailMessageToggleStar =>
      '$_serverUrl/web/dataset/call_kw/mail.message/toggle_message_starred';

  /// Build `{BASE_URL}/web/content/{attachmentId}?access_token={token}` (exact Odoo attachment URL pattern).
  static String buildAttachmentUrl({
    required int attachmentId,
    required String accessToken,
    bool download = false,
  }) => AttachmentUrlBuilder.buildAttachmentUrl(
    attachmentId: attachmentId,
    accessToken: accessToken,
    baseUrl: _serverUrl,
    download: download,
  );

  static String attachmentDownloadUrl(int attachmentId, {String? accessToken}) {
    if (accessToken != null && accessToken.trim().isNotEmpty) {
      return buildAttachmentUrl(
        attachmentId: attachmentId,
        accessToken: accessToken,
        download: true,
      );
    }
    return '$_serverUrl/web/content/$attachmentId?download=true';
  }

  static String attachmentImageUrl(
    int attachmentId, {
    String? accessToken,
    int? width,
    int? height,
  }) {
    if (accessToken != null && accessToken.trim().isNotEmpty) {
      return buildAttachmentUrl(
        attachmentId: attachmentId,
        accessToken: accessToken,
      );
    }
    if (width != null && height != null) {
      return '$_serverUrl/web/image/$attachmentId/${width}x$height';
    }
    return '$_serverUrl/web/content/$attachmentId';
  }

  // ── Custom webrtc_call module endpoints ──────────────────────────────────
  static String get webrtcIceServers => '$_serverUrl/webrtc/ice_servers';
  static String get webrtcDeviceRegister =>
      '$_serverUrl/webrtc/device/register';
  static String get webrtcCallStart => '$_serverUrl/webrtc/call/start';
  static String get webrtcCallAccept => '$_serverUrl/webrtc/call/accept';
  static String get webrtcCallReject => '$_serverUrl/webrtc/call/reject';
  static String get webrtcCallCancel => '$_serverUrl/webrtc/call/cancel';
  static String get webrtcCallEnd => '$_serverUrl/webrtc/call/end';
  static String get webrtcSignal => '$_serverUrl/webrtc/signal';
  static String get webrtcCallHistory => '$_serverUrl/webrtc/call/history';

  // ── Custom Odoo REST /api/* Endpoints (Preserved for 100% Compatibility) ─
  static const String login = '/login';
  static const String logout = '/logout';
  static const String saveFcmToken = '/save_fcm_token';
  static const String users = '/chat/users';
  static const String createChannel = '/chat/channel';
  static const String sendMessage = '/chat/send';
  static const String messageReaction = '/chat/message/reaction';

  // Group endpoints
  static const String createGroup = '/chat/group/create';
  static const String sendGroupMessage = '/chat/group/send';
  static const String getGroupMessages = '/chat/group/messages';
  static const String getAllGroups = '/chat/groups';
  static const String leaveGroup = '/chat/group/leave';

  // Timeouts
  static const Duration connectTimeout = Duration(seconds: 30);
  static const Duration receiveTimeout = Duration(seconds: 30);
  static const Duration sendTimeout = Duration(seconds: 60);

  /// Normalize and validate a server URL string.
  static String normalizeServerUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isNotEmpty &&
        !trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://')) {
      trimmed = 'https://$trimmed';
    }
    return trimmed;
  }

  /// Dynamically update server URL and database from user login or saved settings.
  static void updateConfig({String? serverUrl, String? database}) {
    if (serverUrl != null && serverUrl.trim().isNotEmpty) {
      _serverUrl = normalizeServerUrl(serverUrl);
    }
    if (database != null && database.trim().isNotEmpty) {
      _database = database.trim();
    }
    DioClient.instance.updateBaseUrl(baseUrl);
  }
}
