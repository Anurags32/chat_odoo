import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_environment.dart';

class StorageService {
  static StorageService? _instance;
  static SharedPreferences? _preferences;
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  // In-memory cache of secure tokens so synchronous readers never require
  // plaintext persistence in SharedPreferences.
  static String? _cachedToken;
  static String? _cachedSessionCookie;

  StorageService._();

  static StorageService get instance {
    _instance ??= StorageService._();
    return _instance!;
  }

  // Retired ngrok default hosts that should auto-migrate to the active
  // configured default backend URL when found in cached device storage.
  static const Set<String> _retiredDefaultServerHosts = {
    'sanitizer-marsupial-delegator.ngrok-free.dev',
    '9da9-117-222-140-113.ngrok-free.app',
  };

  static Future<void> init() async {
    _preferences = await SharedPreferences.getInstance();
    await _migrateLegacyPlaintextSecrets();
    await _migrateRetiredDefaultServerUrl();
    await _hydrateSecureCache();
  }

  /// Force-reload SharedPreferences & Keychain/Keystore cache inside a
  /// background isolate (e.g. notification Quick Reply ActionBroadcastReceiver)
  /// so edits made in the main UI isolate are immediately visible.
  static Future<void> reloadForBackgroundIsolate() async {
    try {
      _preferences ??= await SharedPreferences.getInstance();
      await _preferences?.reload();
    } catch (_) {}
    await _migrateRetiredDefaultServerUrl();
    await _hydrateSecureCache();
  }

  static bool _isRetiredDefaultServerUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    final uri = Uri.tryParse(raw.trim());
    final host = uri?.host.toLowerCase();
    return host != null && _retiredDefaultServerHosts.contains(host);
  }

  /// Replace retired default ngrok URLs cached in device storage without
  /// touching custom user-configured server URLs.
  static Future<void> _migrateRetiredDefaultServerUrl() async {
    final target = AppEnvironmentConfig.current.baseUrl.trim();
    if (target.isEmpty) return;

    try {
      final secureUrl = await _secureStorage.read(key: _serverUrlKey);
      if (_isRetiredDefaultServerUrl(secureUrl)) {
        await _secureStorage.write(key: _serverUrlKey, value: target);
      }
    } catch (_) {}

    try {
      final prefsUrl = _preferences?.getString(_serverUrlKey);
      if (_isRetiredDefaultServerUrl(prefsUrl)) {
        await _preferences?.setString(_serverUrlKey, target);
      }
    } catch (_) {}
  }

  /// One-time migration: move any legacy plaintext secrets out of
  /// SharedPreferences into encrypted Keychain/Keystore and delete them.
  static Future<void> _migrateLegacyPlaintextSecrets() async {
    if (_preferences == null) return;
    try {
      final legacyToken = _preferences!.getString(_tokenKey);
      if (legacyToken != null && legacyToken.isNotEmpty) {
        final existing = await _secureStorage.read(key: _tokenKey);
        if (existing == null || existing.isEmpty) {
          await _secureStorage.write(key: _tokenKey, value: legacyToken);
        }
        await _preferences!.remove(_tokenKey);
      }

      final legacyCookie = _preferences!.getString(_sessionCookieKey);
      if (legacyCookie != null && legacyCookie.isNotEmpty) {
        final existing = await _secureStorage.read(key: _sessionCookieKey);
        if (existing == null || existing.isEmpty) {
          await _secureStorage.write(
            key: _sessionCookieKey,
            value: legacyCookie,
          );
        }
        await _preferences!.remove(_sessionCookieKey);
      }
    } catch (e) {
      debugPrint('[Storage] Migration warning: $e');
    }
  }

  static Future<void> _hydrateSecureCache() async {
    try {
      _cachedToken = await _secureStorage.read(key: _tokenKey);
      _cachedSessionCookie = await _secureStorage.read(key: _sessionCookieKey);
    } catch (e) {
      debugPrint('[Storage] Secure cache hydration warning: $e');
    }
  }

  // ── Secure Keys (Keychain / Keystore ONLY) ───────────────────────────────
  static const String _tokenKey = 'session_token';
  static const String _sessionCookieKey = 'session_cookie';
  static const String _serverUrlKey = 'odoo_server_url';
  static const String _databaseKey = 'odoo_database';
  static const String _passwordKey = 'saved_password';
  static const String _loginKey = 'saved_login';

  // ── Non-Secret Prefs Keys ────────────────────────────────────────────────
  static const String _userIdKey = 'user_id';
  static const String _userNameKey = 'user_name';
  static const String _userEmailKey = 'user_email';
  static const String _partnerIdKey = 'partner_id';
  static const String _userAvatarKey = 'user_avatar';
  static const String _expiryTimeKey = 'expiry_time';
  static const String _fcmTokenKey = 'fcm_device_token';
  static const String _pushFidKey = 'fcm_installation_id';
  static const String _pushIdentifierTypeKey = 'push_identifier_type';
  static const String _pushSyncedIdentifierKey = 'push_synced_identifier';
  static const String _pushSyncedTypeKey = 'push_synced_identifier_type';
  static const String _pushSyncedUserIdKey = 'push_synced_user_id';
  static const String _pushSyncedAtMsKey = 'push_synced_at_ms';
  static const String _pushSyncPendingKey = 'push_sync_pending';
  static const String _onboardingCompleteKey = 'onboarding_complete';
  static const String _isDarkModeKey = 'is_dark_mode';
  static const String _themeModeKey = 'theme_mode_pref';
  static const String _cachedContactsKey = 'cached_contacts_json';
  static const String _cachedGroupsKey = 'cached_groups_json';
  static const String _cachedChannelsKey = 'cached_channels_json';
  static const String _cachedMessagesPrefix = 'cached_msgs_channel_';
  static const String _cachedGroupMessagesPrefix = 'cached_group_msgs_';
  static const String _pinnedChannelsKey = 'pinned_channel_keys';
  static const String _mutedChannelsKey = 'muted_channel_keys';
  static const String _archivedChannelsKey = 'archived_channel_keys';
  static const String _unreadCountsKey = 'unread_counts_map';
  static const String _channelSummariesKey = 'channel_summaries_map';
  static const String _pendingRepliesKey = 'pending_offline_replies';
  static const String _notifiedMessageIdsKey = 'notified_message_ids';
  static const String _notifHistoryPrefix = 'notif_history_ch_';
  static const String _cachedCallsKey = 'cached_calls_history_json';

  Future<SharedPreferences?> _ensurePrefs() async {
    if (_preferences != null) return _preferences;
    try {
      _preferences = await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
    return _preferences;
  }

  // ── Server & Database Settings ───────────────────────────────────────────
  Future<void> saveServerConfig({
    required String serverUrl,
    required String database,
  }) async {
    final cleanUrl = serverUrl.trim();
    final cleanDb = database.trim();
    try {
      await _secureStorage.write(key: _serverUrlKey, value: cleanUrl);
      await _secureStorage.write(key: _databaseKey, value: cleanDb);
    } catch (_) {}
    final prefs = await _ensurePrefs();
    await prefs?.setString(_serverUrlKey, cleanUrl);
    await prefs?.setString(_databaseKey, cleanDb);
  }

  Future<String?> getServerUrl() async {
    try {
      final secure = await _secureStorage.read(key: _serverUrlKey);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (_) {}
    final prefs = await _ensurePrefs();
    return prefs?.getString(_serverUrlKey);
  }

  Future<String?> getDatabase() async {
    try {
      final secure = await _secureStorage.read(key: _databaseKey);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (_) {}
    final prefs = await _ensurePrefs();
    return prefs?.getString(_databaseKey);
  }

  // ── Secure Credentials & Tokens (NEVER stored in SharedPreferences) ──────
  Future<void> saveCredentials({
    required String login,
    required String password,
  }) async {
    try {
      await _secureStorage.write(key: _loginKey, value: login);
      await _secureStorage.write(key: _passwordKey, value: password);
    } catch (e) {
      debugPrint('[Storage] Failed to save credentials securely: $e');
    }
  }

  Future<String?> getSavedLogin() async {
    try {
      return await _secureStorage.read(key: _loginKey);
    } catch (_) {
      return null;
    }
  }

  Future<String?> getSavedPassword() async {
    try {
      return await _secureStorage.read(key: _passwordKey);
    } catch (_) {
      return null;
    }
  }

  Future<bool> saveToken(String token) async {
    _cachedToken = token;
    try {
      await _secureStorage.write(key: _tokenKey, value: token);
      return true;
    } catch (e) {
      debugPrint('[Storage] Failed to write secure token: $e');
      return false;
    }
  }

  Future<String?> getToken() async {
    if (_cachedToken != null && _cachedToken!.isNotEmpty) {
      return _cachedToken;
    }
    try {
      final token = await _secureStorage.read(key: _tokenKey);
      if (token != null && token.isNotEmpty) {
        _cachedToken = token;
        return token;
      }
    } catch (_) {}
    return null;
  }

  Future<bool> saveSessionCookie(String cookie) async {
    _cachedSessionCookie = cookie;
    try {
      await _secureStorage.write(key: _sessionCookieKey, value: cookie);
      return true;
    } catch (e) {
      debugPrint('[Storage] Failed to write secure session cookie: $e');
      return false;
    }
  }

  Future<String?> getSessionCookie() async {
    if (_cachedSessionCookie != null && _cachedSessionCookie!.isNotEmpty) {
      return _cachedSessionCookie;
    }
    try {
      final cookie = await _secureStorage.read(key: _sessionCookieKey);
      if (cookie != null && cookie.isNotEmpty) {
        _cachedSessionCookie = cookie;
        return cookie;
      }
    } catch (_) {}
    return null;
  }

  /// Synchronous accessor backed by the in-memory secure cache (never plaintext prefs).
  String? getSessionCookieSync() => _cachedSessionCookie;

  String? getTokenSync() => _cachedToken;

  // ── FCM Token & FID Push Registration Metadata ───────────────────────────
  /// Persist legacy FCM registration token in its dedicated key.
  Future<bool> saveFcmToken(String token) async {
    final prefs = await _ensurePrefs();
    return await prefs?.setString(_fcmTokenKey, token) ?? false;
  }

  /// Read legacy FCM registration token (never mixed with FID storage).
  Future<String?> getFcmToken() async {
    final prefs = await _ensurePrefs();
    return prefs?.getString(_fcmTokenKey);
  }

  /// Persist registered Firebase Installation ID (FID) in its dedicated key.
  Future<bool> savePushFid(String fid) async {
    final prefs = await _ensurePrefs();
    return await prefs?.setString(_pushFidKey, fid) ?? false;
  }

  /// Read registered Firebase Installation ID (FID) (never mixed with legacy token).
  Future<String?> getPushFid() async {
    final prefs = await _ensurePrefs();
    return prefs?.getString(_pushFidKey);
  }

  /// Record explicit identifier type (`'fcm_token'` or `'fid'`).
  Future<bool> savePushIdentifierType(String type) async {
    final prefs = await _ensurePrefs();
    return await prefs?.setString(_pushIdentifierTypeKey, type) ?? false;
  }

  Future<String?> getPushIdentifierType() async {
    final prefs = await _ensurePrefs();
    return prefs?.getString(_pushIdentifierTypeKey);
  }

  /// Mark a push identifier as successfully synchronized for [userId].
  Future<void> savePushSyncSuccess({
    required String identifier,
    required String identifierType,
    required int userId,
    required int syncedAtMs,
  }) async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return;
    await Future.wait([
      prefs.setString(_pushSyncedIdentifierKey, identifier),
      prefs.setString(_pushSyncedTypeKey, identifierType),
      prefs.setInt(_pushSyncedUserIdKey, userId),
      prefs.setInt(_pushSyncedAtMsKey, syncedAtMs),
      prefs.setBool(_pushSyncPendingKey, false),
    ]);
  }

  Future<void> setPushSyncPending(bool pending) async {
    final prefs = await _ensurePrefs();
    await prefs?.setBool(_pushSyncPendingKey, pending);
  }

  Future<bool> isPushSyncPending() async {
    final prefs = await _ensurePrefs();
    return prefs?.getBool(_pushSyncPendingKey) ?? false;
  }

  Future<String?> getPushSyncedIdentifier() async {
    final prefs = await _ensurePrefs();
    return prefs?.getString(_pushSyncedIdentifierKey);
  }

  Future<String?> getPushSyncedIdentifierType() async {
    final prefs = await _ensurePrefs();
    return prefs?.getString(_pushSyncedTypeKey);
  }

  Future<int?> getPushSyncedUserId() async {
    final prefs = await _ensurePrefs();
    return prefs?.getInt(_pushSyncedUserIdKey);
  }

  Future<int?> getPushSyncedAtMs() async {
    final prefs = await _ensurePrefs();
    return prefs?.getInt(_pushSyncedAtMsKey);
  }

  /// Clear user-scoped push synchronization metadata (e.g. on logout,
  /// session expiration, or unregister) while preserving device-level
  /// identifiers so the next login re-synchronizes to the new account.
  Future<void> clearPushSyncMetadata({bool markPending = true}) async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return;
    await Future.wait([
      prefs.remove(_pushSyncedIdentifierKey),
      prefs.remove(_pushSyncedTypeKey),
      prefs.remove(_pushSyncedUserIdKey),
      prefs.remove(_pushSyncedAtMsKey),
      prefs.setBool(_pushSyncPendingKey, markPending),
    ]);
  }

  // ── User Data ────────────────────────────────────────────────────────────
  /// Save authenticated user metadata. Passing an empty or null [expiryTime]
  /// preserves any existing valid expiry timestamp instead of wiping it.
  Future<bool> saveUserData({
    required int userId,
    required String userName,
    String? expiryTime,
    int? partnerId,
    String? email,
    String? avatar,
  }) async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return false;
    final ops = <Future<bool>>[
      prefs.setInt(_userIdKey, userId),
      prefs.setString(_userNameKey, userName),
    ];
    if (expiryTime != null && expiryTime.trim().isNotEmpty) {
      ops.add(prefs.setString(_expiryTimeKey, expiryTime.trim()));
    }
    if (partnerId != null && partnerId > 0) {
      ops.add(prefs.setInt(_partnerIdKey, partnerId));
    }
    if (email != null && email.trim().isNotEmpty) {
      ops.add(prefs.setString(_userEmailKey, email.trim()));
    }
    if (avatar != null && avatar.isNotEmpty) {
      ops.add(prefs.setString(_userAvatarKey, avatar));
    }
    final results = await Future.wait(ops);
    return results.every((result) => result);
  }

  Future<int?> getUserId() async => (await _ensurePrefs())?.getInt(_userIdKey);
  Future<String?> getUserName() async =>
      (await _ensurePrefs())?.getString(_userNameKey);
  Future<String?> getUserEmail() async =>
      (await _ensurePrefs())?.getString(_userEmailKey);
  Future<int?> getPartnerId() async =>
      (await _ensurePrefs())?.getInt(_partnerIdKey);

  /// Persist the logged-in user's Odoo `res.partner` ID without disturbing
  /// other stored profile fields.
  Future<bool> savePartnerId(int partnerId) async {
    if (partnerId <= 0) return false;
    final prefs = await _ensurePrefs();
    return await prefs?.setInt(_partnerIdKey, partnerId) ?? false;
  }

  Future<String?> getUserAvatar() async =>
      (await _ensurePrefs())?.getString(_userAvatarKey);
  Future<String?> getExpiryTime() async =>
      (await _ensurePrefs())?.getString(_expiryTimeKey);

  Future<Map<String, dynamic>?> getUserData() async {
    final userId = await getUserId();
    final userName = await getUserName();
    final token = await getToken();
    final expiryTime = await getExpiryTime();

    if (userId == null || userName == null || token == null) {
      return null;
    }

    return {
      'user_id': userId,
      'user_name': userName,
      'expiry_time': expiryTime,
      'partner_id': await getPartnerId(),
      'email': await getUserEmail(),
      'avatar': await getUserAvatar(),
    };
  }

  // ── Onboarding & Theme Preferences ───────────────────────────────────────
  Future<bool> isOnboardingComplete() async {
    return (await _ensurePrefs())?.getBool(_onboardingCompleteKey) ?? false;
  }

  Future<void> setOnboardingComplete(bool complete) async {
    await (await _ensurePrefs())?.setBool(_onboardingCompleteKey, complete);
  }

  Future<bool> isDarkMode() async {
    return (await _ensurePrefs())?.getBool(_isDarkModeKey) ?? false;
  }

  Future<void> setDarkMode(bool isDark) async {
    await (await _ensurePrefs())?.setBool(_isDarkModeKey, isDark);
  }

  Future<String> getThemeModePreference() async {
    return (await _ensurePrefs())?.getString(_themeModeKey) ?? 'system';
  }

  Future<void> setThemeModePreference(String mode) async {
    await (await _ensurePrefs())?.setString(_themeModeKey, mode);
  }

  // ── Conversation Preferences (Pin / Mute / Archive / Unread / Summaries) ─
  Future<Set<String>> _getStringSet(String key) async {
    final list = (await _ensurePrefs())?.getStringList(key) ?? const <String>[];
    return list.toSet();
  }

  Future<void> _saveStringSet(String key, Set<String> values) async {
    await (await _ensurePrefs())?.setStringList(key, values.toList());
  }

  Future<Set<String>> getPinnedConversationKeys() =>
      _getStringSet(_pinnedChannelsKey);
  Future<void> savePinnedConversationKeys(Set<String> keys) =>
      _saveStringSet(_pinnedChannelsKey, keys);

  Future<Set<String>> getMutedConversationKeys() =>
      _getStringSet(_mutedChannelsKey);
  Future<void> saveMutedConversationKeys(Set<String> keys) =>
      _saveStringSet(_mutedChannelsKey, keys);

  Future<Set<String>> getArchivedConversationKeys() =>
      _getStringSet(_archivedChannelsKey);
  Future<void> saveArchivedConversationKeys(Set<String> keys) =>
      _saveStringSet(_archivedChannelsKey, keys);

  Future<Map<String, int>> getUnreadCounts() async {
    final raw = (await _ensurePrefs())?.getString(_unreadCountsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, (v is int) ? v : 0));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveUnreadCounts(Map<String, int> counts) async {
    await (await _ensurePrefs())?.setString(
      _unreadCountsKey,
      jsonEncode(counts),
    );
  }

  Future<Map<String, Map<String, dynamic>>> getChannelSummaries() async {
    final raw = (await _ensurePrefs())?.getString(_channelSummariesKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, (v as Map).cast<String, dynamic>()));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveChannelSummaries(
    Map<String, Map<String, dynamic>> summaries,
  ) async {
    await (await _ensurePrefs())?.setString(
      _channelSummariesKey,
      jsonEncode(summaries),
    );
  }

  // ── Offline Pending Messages / Quick Replies Queue ───────────────────────
  Future<List<Map<String, dynamic>>> getPendingReplies() async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return [];
    await prefs.reload();
    final raw = prefs.getString(_pendingRepliesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> enqueuePendingReply(Map<String, dynamic> item) async {
    final existing = await getPendingReplies();
    final dedupKey = item['client_id']?.toString();
    if (dedupKey != null &&
        existing.any((e) => e['client_id']?.toString() == dedupKey)) {
      return;
    }
    existing.add(item);
    if (existing.length > 100) {
      existing.removeRange(0, existing.length - 100);
    }
    await (await _ensurePrefs())?.setString(
      _pendingRepliesKey,
      jsonEncode(existing),
    );
  }

  Future<void> savePendingReplies(List<Map<String, dynamic>> items) async {
    await (await _ensurePrefs())?.setString(
      _pendingRepliesKey,
      jsonEncode(items),
    );
  }

  // ── Notification Deduplication & Per-Channel History ─────────────────────
  Future<bool> wasMessageNotified(String dedupId) async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return false;
    await prefs.reload();
    final list =
        prefs.getStringList(_notifiedMessageIdsKey) ?? const <String>[];
    return list.contains(dedupId);
  }

  Future<void> markMessageNotified(String dedupId) async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return;
    await prefs.reload();
    final list = List<String>.from(
      prefs.getStringList(_notifiedMessageIdsKey) ?? const <String>[],
    );
    if (!list.contains(dedupId)) {
      list.add(dedupId);
      if (list.length > 200) {
        list.removeRange(0, list.length - 200);
      }
      await prefs.setStringList(_notifiedMessageIdsKey, list);
    }
  }

  Future<List<Map<String, dynamic>>> getNotificationHistory(
    int channelId,
  ) async {
    final prefs = await _ensurePrefs();
    if (prefs == null) return [];
    await prefs.reload();
    final raw = prefs.getString('$_notifHistoryPrefix$channelId');
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> appendNotificationHistory(
    int channelId, {
    required String sender,
    required String text,
    required int timestampMs,
    bool isMe = false,
  }) async {
    final list = await getNotificationHistory(channelId);
    list.add({
      'sender': sender,
      'text': text,
      'timestamp': timestampMs,
      'is_me': isMe,
    });
    if (list.length > 10) {
      list.removeRange(0, list.length - 10);
    }
    await (await _ensurePrefs())?.setString(
      '$_notifHistoryPrefix$channelId',
      jsonEncode(list),
    );
    return list;
  }

  Future<void> clearNotificationHistory(int channelId) async {
    await (await _ensurePrefs())?.remove('$_notifHistoryPrefix$channelId');
  }

  // ── Offline Caching for Contacts, Groups, Channels, Messages ─────────────
  Future<void> cacheContacts(List<dynamic> contactsJson) async {
    await (await _ensurePrefs())?.setString(
      _cachedContactsKey,
      jsonEncode(contactsJson),
    );
  }

  Future<List<dynamic>?> getCachedContacts() async {
    final raw = (await _ensurePrefs())?.getString(_cachedContactsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheGroups(List<dynamic> groupsJson) async {
    await (await _ensurePrefs())?.setString(
      _cachedGroupsKey,
      jsonEncode(groupsJson),
    );
  }

  Future<List<dynamic>?> getCachedGroups() async {
    final raw = (await _ensurePrefs())?.getString(_cachedGroupsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheChannels(List<dynamic> channelsJson) async {
    await (await _ensurePrefs())?.setString(
      _cachedChannelsKey,
      jsonEncode(channelsJson),
    );
  }

  Future<List<dynamic>?> getCachedChannels() async {
    final raw = (await _ensurePrefs())?.getString(_cachedChannelsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheMessages(int keyId, List<dynamic> messagesJson) async {
    // Keep at most last 150 messages cached per conversation to bound storage size
    final trimmed = messagesJson.length > 150
        ? messagesJson.sublist(messagesJson.length - 150)
        : messagesJson;
    await (await _ensurePrefs())?.setString(
      '$_cachedMessagesPrefix$keyId',
      jsonEncode(trimmed),
    );
  }

  Future<List<dynamic>?> getCachedMessages(int keyId) async {
    final raw = (await _ensurePrefs())?.getString(
      '$_cachedMessagesPrefix$keyId',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheGroupMessages(
    int channelId,
    List<dynamic> messagesJson,
  ) async {
    final trimmed = messagesJson.length > 150
        ? messagesJson.sublist(messagesJson.length - 150)
        : messagesJson;
    await (await _ensurePrefs())?.setString(
      '$_cachedGroupMessagesPrefix$channelId',
      jsonEncode(trimmed),
    );
  }

  Future<List<dynamic>?> getCachedGroupMessages(int channelId) async {
    final raw = (await _ensurePrefs())?.getString(
      '$_cachedGroupMessagesPrefix$channelId',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearCachedMessages(int keyId) async {
    await (await _ensurePrefs())?.remove('$_cachedMessagesPrefix$keyId');
  }

  Future<void> clearCachedGroupMessages(int channelId) async {
    await (await _ensurePrefs())?.remove(
      '$_cachedGroupMessagesPrefix$channelId',
    );
  }

  /// Local-only Clear Chat watermark: messages with `id <= watermark` are hidden
  /// from the local chat viewport until newer messages arrive (never alters Odoo DB).
  Future<void> setChannelClearedBeforeId(int channelId, int messageId) async {
    await (await _ensurePrefs())?.setInt(
      'chat_cleared_before_$channelId',
      messageId,
    );
  }

  Future<int> getChannelClearedBeforeId(int channelId) async {
    return (await _ensurePrefs())?.getInt('chat_cleared_before_$channelId') ??
        0;
  }

  // ── Call History Caching ──────────────────────────────────────────────────
  Future<void> saveCallRecord(Map<String, dynamic> callJson) async {
    try {
      final existing = await getCallHistory();
      existing.insert(0, callJson);
      if (existing.length > 50) {
        existing.removeRange(50, existing.length);
      }
      await (await _ensurePrefs())?.setString(
        _cachedCallsKey,
        jsonEncode(existing),
      );
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getCallHistory() async {
    final raw = (await _ensurePrefs())?.getString(_cachedCallsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
    } catch (_) {
      return [];
    }
  }

  // ── Clear & Logout ───────────────────────────────────────────────────────
  Future<bool> clearAll({bool preserveServerConfig = true}) async {
    final savedServer = preserveServerConfig ? await getServerUrl() : null;
    final savedDb = preserveServerConfig ? await getDatabase() : null;
    final onboardingDone = await isOnboardingComplete();
    final isDark = await isDarkMode();
    final themeMode = await getThemeModePreference();
    final savedFcmToken = await getFcmToken();
    final savedPushFid = await getPushFid();
    final savedPushType = await getPushIdentifierType();

    _cachedToken = null;
    _cachedSessionCookie = null;

    try {
      await _secureStorage.deleteAll();
    } catch (_) {}

    final prefs = await _ensurePrefs();
    final success = await prefs?.clear() ?? true;

    // Retain non-auth device preferences, device push identifiers & server endpoint.
    // User-scoped sync metadata is intentionally NOT restored so the next account
    // signing in on this device always re-synchronizes its push mapping.
    await setOnboardingComplete(onboardingDone);
    await setDarkMode(isDark);
    await setThemeModePreference(themeMode);
    if (savedFcmToken != null && savedFcmToken.isNotEmpty) {
      await saveFcmToken(savedFcmToken);
    }
    if (savedPushFid != null && savedPushFid.isNotEmpty) {
      await savePushFid(savedPushFid);
    }
    if (savedPushType != null && savedPushType.isNotEmpty) {
      await savePushIdentifierType(savedPushType);
    }
    final hasDeviceIdentifier =
        (savedFcmToken != null && savedFcmToken.isNotEmpty) ||
        (savedPushFid != null && savedPushFid.isNotEmpty);
    if (hasDeviceIdentifier) {
      await setPushSyncPending(true);
    }
    if (preserveServerConfig && savedServer != null && savedServer.isNotEmpty) {
      await saveServerConfig(serverUrl: savedServer, database: savedDb ?? '');
    }
    return success;
  }

  Future<bool> isLoggedIn() async {
    final token = await getToken();
    if (token == null || token.isEmpty) return false;

    final expiryTime = await getExpiryTime();
    if (expiryTime != null && expiryTime.trim().isNotEmpty) {
      try {
        final normalized = expiryTime.contains(' ') && !expiryTime.contains('T')
            ? expiryTime.replaceFirst(' ', 'T')
            : expiryTime;
        final expiry = DateTime.parse(normalized);
        if (DateTime.now().isAfter(expiry)) {
          await clearAll();
          return false;
        }
      } catch (_) {
        // Keep session active if backend returns a non-ISO expiry format;
        // 401 interceptor will catch actual server-side expiration.
        return true;
      }
    }
    return true;
  }
}
