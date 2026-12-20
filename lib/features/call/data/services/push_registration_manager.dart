import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../../../../core/config/app_environment.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/storage/storage_service.dart';

/// Explicit push identifier classification persisted in storage.
///
/// Never infer identifier type from string length or format.
enum PushIdentifierType {
  fcmToken('fcm_token'),
  fid('fid');

  const PushIdentifierType(this.storageValue);
  final String storageValue;

  static PushIdentifierType? fromStorage(String? raw) {
    for (final value in PushIdentifierType.values) {
      if (value.storageValue == raw) return value;
    }
    return null;
  }
}

/// Outcome of attempting to synchronize a push identifier with the backend.
enum PushSyncStatus { synced, unauthorized, retryableFailure, notLoggedIn }

class PushSyncResult {
  const PushSyncResult({required this.status, this.statusCode, this.message});

  final PushSyncStatus status;
  final int? statusCode;
  final String? message;

  bool get isSuccess => status == PushSyncStatus.synced;
}

/// Mask a sensitive push identifier (FID or FCM token) for debug logs.
///
/// Never returns the full raw identifier.
String maskPushIdentifier(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '<empty>';
  if (trimmed.length <= 8) return '*** (len=${trimmed.length})';
  return '${trimmed.substring(0, 4)}...${trimmed.substring(trimmed.length - 4)} (len=${trimmed.length})';
}

/// Thin abstraction over [FirebaseMessaging] registration APIs for testing.
abstract class MessagingRegistrationClient {
  Stream<String> get onRegistered;
  Stream<String> get onUnregistered;
  Future<void> register();
  Future<void> unregister();
  Future<String?> getAPNSToken();
  Future<AuthorizationStatus> getAuthorizationStatus();
  Future<AuthorizationStatus> requestNotificationPermission();

  // Legacy FCM token APIs (invoked only in PushRegistrationMode.legacyToken).
  Stream<String> get onTokenRefresh;
  Future<String?> getToken();
  Future<void> deleteToken();
}

/// Production [MessagingRegistrationClient] backed by [FirebaseMessaging.instance].
class FirebaseMessagingRegistrationClient
    implements MessagingRegistrationClient {
  FirebaseMessagingRegistrationClient({FirebaseMessaging? messaging})
    : _messagingOverride = messaging;

  final FirebaseMessaging? _messagingOverride;

  FirebaseMessaging get _messaging =>
      _messagingOverride ?? FirebaseMessaging.instance;

  @override
  Stream<String> get onRegistered => _messaging.onRegistered;

  @override
  Stream<String> get onUnregistered => _messaging.onUnregistered;

  @override
  Future<void> register() => _messaging.register();

  @override
  Future<void> unregister() => _messaging.unregister();

  @override
  Future<String?> getAPNSToken() => _messaging.getAPNSToken();

  @override
  Future<AuthorizationStatus> getAuthorizationStatus() async {
    final settings = await _messaging.getNotificationSettings();
    return settings.authorizationStatus;
  }

  @override
  Future<AuthorizationStatus> requestNotificationPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    return settings.authorizationStatus;
  }

  @override
  Stream<String> get onTokenRefresh {
    // ignore: deprecated_member_use
    return _messaging.onTokenRefresh;
  }

  @override
  Future<String?> getToken() {
    // ignore: deprecated_member_use
    return _messaging.getToken();
  }

  @override
  Future<void> deleteToken() {
    // ignore: deprecated_member_use
    return _messaging.deleteToken();
  }
}

/// Persistence contract used by [PushRegistrationManager].
abstract class PushRegistrationStore {
  Future<void> saveIdentifier(String identifier, PushIdentifierType type);
  Future<String?> getIdentifier(PushIdentifierType type);
  Future<PushIdentifierType?> getStoredIdentifierType();
  Future<bool> isLoggedIn();
  Future<int?> getUserId();
  Future<String?> getSyncedIdentifier();
  Future<PushIdentifierType?> getSyncedIdentifierType();
  Future<int?> getSyncedUserId();
  Future<int?> getSyncedAtMs();
  Future<bool> isSyncPending();
  Future<void> setSyncPending(bool pending);
  Future<void> saveSyncSuccess({
    required String identifier,
    required PushIdentifierType type,
    required int userId,
    required int syncedAtMs,
  });
  Future<void> clearSyncMetadata({required bool markPending});
}

/// [PushRegistrationStore] backed by [StorageService].
class StorageServicePushStore implements PushRegistrationStore {
  StorageServicePushStore({StorageService? storage})
    : _storage = storage ?? StorageService.instance;

  final StorageService _storage;

  @override
  Future<void> saveIdentifier(
    String identifier,
    PushIdentifierType type,
  ) async {
    switch (type) {
      case PushIdentifierType.fid:
        await _storage.savePushFid(identifier);
      case PushIdentifierType.fcmToken:
        await _storage.saveFcmToken(identifier);
    }
    await _storage.savePushIdentifierType(type.storageValue);
  }

  @override
  Future<String?> getIdentifier(PushIdentifierType type) {
    switch (type) {
      case PushIdentifierType.fid:
        return _storage.getPushFid();
      case PushIdentifierType.fcmToken:
        return _storage.getFcmToken();
    }
  }

  @override
  Future<PushIdentifierType?> getStoredIdentifierType() async {
    return PushIdentifierType.fromStorage(
      await _storage.getPushIdentifierType(),
    );
  }

  @override
  Future<bool> isLoggedIn() => _storage.isLoggedIn();

  @override
  Future<int?> getUserId() => _storage.getUserId();

  @override
  Future<String?> getSyncedIdentifier() => _storage.getPushSyncedIdentifier();

  @override
  Future<PushIdentifierType?> getSyncedIdentifierType() async {
    return PushIdentifierType.fromStorage(
      await _storage.getPushSyncedIdentifierType(),
    );
  }

  @override
  Future<int?> getSyncedUserId() => _storage.getPushSyncedUserId();

  @override
  Future<int?> getSyncedAtMs() => _storage.getPushSyncedAtMs();

  @override
  Future<bool> isSyncPending() => _storage.isPushSyncPending();

  @override
  Future<void> setSyncPending(bool pending) =>
      _storage.setPushSyncPending(pending);

  @override
  Future<void> saveSyncSuccess({
    required String identifier,
    required PushIdentifierType type,
    required int userId,
    required int syncedAtMs,
  }) {
    return _storage.savePushSyncSuccess(
      identifier: identifier,
      identifierType: type.storageValue,
      userId: userId,
      syncedAtMs: syncedAtMs,
    );
  }

  @override
  Future<void> clearSyncMetadata({required bool markPending}) {
    return _storage.clearPushSyncMetadata(markPending: markPending);
  }
}

typedef PushIdentifierUploader =
    Future<PushSyncResult> Function({
      required String identifier,
      required PushIdentifierType type,
      required int userId,
    });

/// Build the JSON payload posted to `ApiConstants.saveFcmToken`.
///
/// Preserves the legacy `{"fcm_token": ...}` contract by default until the
/// Odoo backend confirms a dedicated FID field or `identifier_type` key.
Map<String, dynamic> buildPushRegistrationPayload({
  required String identifier,
  required PushIdentifierType type,
  String? tokenFieldOverride,
  bool? includeIdentifierTypeOverride,
}) {
  final field = (tokenFieldOverride ?? AppEnvironmentConfig.pushTokenField)
      .trim();
  final resolvedField = field.isEmpty ? 'fcm_token' : field;
  final includeType =
      includeIdentifierTypeOverride ??
      AppEnvironmentConfig.pushIncludeIdentifierType;
  return <String, dynamic>{
    resolvedField: identifier,
    if (includeType) 'identifier_type': type.storageValue,
  };
}

/// Centralized coordinator for FCM registration and backend synchronization.
///
/// Supports both legacy registration token mode and Firebase Installation ID
/// (FID) mode via [mode], strictly preventing mixing/fallback between them.
class PushRegistrationManager {
  PushRegistrationManager({
    PushRegistrationMode? mode,
    MessagingRegistrationClient? client,
    PushRegistrationStore? store,
    PushIdentifierUploader? uploader,
    bool? isIOS,
    bool? unregisterOnLogout,
    Duration syncFreshnessWindow = const Duration(hours: 24),
    List<Duration> retryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 30),
    ],
    List<Duration> apnsRetryDelays = const [
      Duration(milliseconds: 250),
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
    DateTime Function()? clock,
    bool logEnabled = kDebugMode,
  }) : mode = mode ?? AppEnvironmentConfig.pushRegistrationMode,
       _client = client ?? FirebaseMessagingRegistrationClient(),
       _store = store ?? StorageServicePushStore(),
       _uploader = uploader ?? defaultUploadViaDio,
       _isIOS = isIOS ?? (!kIsWeb && Platform.isIOS),
       _unregisterOnLogout =
           unregisterOnLogout ?? AppEnvironmentConfig.pushUnregisterOnLogout,
       _syncFreshnessWindow = syncFreshnessWindow,
       _retryDelays = retryDelays,
       _apnsRetryDelays = apnsRetryDelays,
       _clock = clock ?? DateTime.now,
       _logEnabled = logEnabled;

  /// Shared process-wide instance so [PushNotificationService],
  /// [AuthApiService], and [MyApp] coordinate listeners and sync state.
  static final PushRegistrationManager shared = PushRegistrationManager();

  final PushRegistrationMode mode;
  final MessagingRegistrationClient _client;
  final PushRegistrationStore _store;
  final PushIdentifierUploader _uploader;
  final bool _isIOS;
  final bool _unregisterOnLogout;
  final Duration _syncFreshnessWindow;
  final List<Duration> _retryDelays;
  final List<Duration> _apnsRetryDelays;
  final DateTime Function() _clock;
  final bool _logEnabled;

  bool _listenersAttached = false;
  bool _disposed = false;
  StreamSubscription<String>? _registeredSub;
  StreamSubscription<String>? _unregisteredSub;
  StreamSubscription<String>? _tokenRefreshSub;

  // Monotonic generation bumped on logout, session expiry, unregister, or
  // identifier rotation so stale in-flight HTTP responses cannot overwrite
  // newer registration state.
  int _generation = 0;
  int _retryAttempt = 0;
  Timer? _retryTimer;

  // Single-flight deduplication for identical in-flight uploads.
  String? _inFlightKey;
  Future<PushSyncResult>? _inFlightFuture;

  PushIdentifierType get activeIdentifierType =>
      mode == PushRegistrationMode.fid
      ? PushIdentifierType.fid
      : PushIdentifierType.fcmToken;

  /// Default backend uploader using [DioClient.instance].
  static Future<PushSyncResult> defaultUploadViaDio({
    required String identifier,
    required PushIdentifierType type,
    required int userId,
  }) async {
    return uploadIdentifierWithDio(
      dioClient: DioClient.instance,
      identifier: identifier,
      type: type,
    );
  }

  /// Upload [identifier] to `POST /api/save_fcm_token` using [dioClient].
  static Future<PushSyncResult> uploadIdentifierWithDio({
    required DioClient dioClient,
    required String identifier,
    required PushIdentifierType type,
    String? tokenFieldOverride,
    bool? includeIdentifierTypeOverride,
  }) async {
    try {
      final payload = buildPushRegistrationPayload(
        identifier: identifier,
        type: type,
        tokenFieldOverride: tokenFieldOverride,
        includeIdentifierTypeOverride: includeIdentifierTypeOverride,
      );
      final response = await dioClient.post(
        ApiConstants.saveFcmToken,
        data: payload,
      );
      final statusCode = response.statusCode;
      if (statusCode == 401 || statusCode == 403) {
        return PushSyncResult(
          status: PushSyncStatus.unauthorized,
          statusCode: statusCode,
          message: 'Session unauthorized',
        );
      }
      if (statusCode == 200 && response.data is Map) {
        final data = response.data as Map;
        if (data['success'] == true || data['status'] == 'success') {
          return PushSyncResult(
            status: PushSyncStatus.synced,
            statusCode: statusCode,
            message: data['message']?.toString(),
          );
        }
      }
      return PushSyncResult(
        status: PushSyncStatus.retryableFailure,
        statusCode: statusCode,
        message: 'Backend did not confirm success (HTTP $statusCode)',
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      if (statusCode == 401 || statusCode == 403) {
        return PushSyncResult(
          status: PushSyncStatus.unauthorized,
          statusCode: statusCode,
          message: 'Session unauthorized',
        );
      }
      return PushSyncResult(
        status: PushSyncStatus.retryableFailure,
        statusCode: statusCode,
        message: e.message ?? 'Network failure',
      );
    } catch (e) {
      return PushSyncResult(
        status: PushSyncStatus.retryableFailure,
        message: e.toString(),
      );
    }
  }

  /// Attach listeners (once), check permission without redundant prompts,
  /// and trigger registration for the active [mode].
  Future<void> initializeAndRegister({bool checkPermissions = true}) async {
    _disposed = false;
    attachListeners();

    if (checkPermissions) {
      await _ensurePermissionWithoutDuplicatePrompt();
    }

    // Retry any previously persisted pending registration immediately if
    // already logged in without triggering a duplicate registration call.
    unawaited(retryPendingSync(triggerRegistrationIfMissing: false));

    await triggerRegistration();
  }

  /// Register stream listeners before calling `register()` / `getToken()`.
  ///
  /// Idempotent: calling multiple times will never create duplicate subscriptions.
  void attachListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;

    if (mode == PushRegistrationMode.fid) {
      _registeredSub = _client.onRegistered.listen(
        (String fid) {
          unawaited(_handleIdentifierReceived(fid, PushIdentifierType.fid));
        },
        onError: (Object error, StackTrace stackTrace) {
          _log('[FCM][FID] onRegistered stream error: $error');
        },
      );
      _unregisteredSub = _client.onUnregistered.listen(
        (String fid) {
          unawaited(_handleUnregistered(fid));
        },
        onError: (Object error, StackTrace stackTrace) {
          _log('[FCM][FID] onUnregistered stream error: $error');
        },
      );
    } else {
      _tokenRefreshSub = _client.onTokenRefresh.listen(
        (String token) {
          unawaited(
            _handleIdentifierReceived(token, PushIdentifierType.fcmToken),
          );
        },
        onError: (Object error, StackTrace stackTrace) {
          _log('[FCM] onTokenRefresh stream error: $error');
        },
      );
    }
  }

  Future<void> _ensurePermissionWithoutDuplicatePrompt() async {
    try {
      final current = await _client.getAuthorizationStatus();
      if (current == AuthorizationStatus.notDetermined) {
        final updated = await _client.requestNotificationPermission();
        _log('[Push] Authorization status after request: $updated');
      } else {
        _log('[Push] Existing authorization status: $current');
      }
    } catch (e) {
      _log('[Push] Permission status check error: $e');
    }
  }

  /// Trigger FCM registration for the active [mode] without ever falling back
  /// from FID mode to legacy `getToken()`.
  Future<String?> triggerRegistration() async {
    attachListeners();

    if (_isIOS) {
      final apnsToken = await _waitForApnsTokenBounded();
      if (apnsToken == null) {
        _log(
          '[FCM] APNs token unavailable after bounded retries; deferring manual fetch.',
        );
        if (mode == PushRegistrationMode.legacyToken) {
          // Legacy getToken() throws `apns-token-not-set` on iOS when APNs is null.
          return null;
        }
      }
    }

    if (mode == PushRegistrationMode.fid) {
      try {
        await _client.register();
        _log('[FCM][FID] register() invoked; awaiting onRegistered callback.');
      } catch (e) {
        _log('[FCM][FID] register() failed: $e');
      }
      // register() does not return the FID; it arrives on onRegistered.
      return _store.getIdentifier(PushIdentifierType.fid);
    }

    try {
      final token = await _client.getToken();
      if (token == null || token.trim().isEmpty) {
        _log('[FCM] getToken() returned empty value.');
        return null;
      }
      final trimmed = token.trim();
      await _handleIdentifierReceived(trimmed, PushIdentifierType.fcmToken);
      return trimmed;
    } catch (e) {
      _log('[FCM] getToken() failed: $e');
      return null;
    }
  }

  Future<String?> _waitForApnsTokenBounded() async {
    for (var attempt = 0; attempt <= _apnsRetryDelays.length; attempt++) {
      try {
        final token = await _client.getAPNSToken();
        if (token != null && token.trim().isNotEmpty) {
          _log('[FCM] iOS APNs token received (${token.trim().length} chars).');
          return token.trim();
        }
      } catch (e) {
        _log('[FCM] getAPNSToken() error on attempt ${attempt + 1}: $e');
      }

      if (attempt < _apnsRetryDelays.length && !_disposed) {
        await Future<void>.delayed(_apnsRetryDelays[attempt]);
      }
    }
    return null;
  }

  Future<void> _handleIdentifierReceived(
    String rawIdentifier,
    PushIdentifierType type,
  ) async {
    final identifier = rawIdentifier.trim();
    if (identifier.isEmpty) return;

    final previous = await _store.getIdentifier(type);
    final rotated = previous != null && previous != identifier;
    if (rotated) {
      _generation++;
      _cancelRetryTimer();
      _log(
        '[FCM] Identifier rotated (${type.storageValue}): ${maskPushIdentifier(identifier)}',
      );
      await _store.setSyncPending(true);
    } else {
      _log(
        '[FCM] Identifier received (${type.storageValue}): ${maskPushIdentifier(identifier)}',
      );
    }

    await _store.saveIdentifier(identifier, type);
    await syncCurrentIdentifier(reason: rotated ? 'rotation' : 'callback');
  }

  Future<void> _handleUnregistered(String rawFid) async {
    final fid = rawFid.trim();
    _generation++;
    _cancelRetryTimer();
    _log(
      '[FCM][FID] Unregistered callback received: ${maskPushIdentifier(fid)}',
    );
    final currentFid = await _store.getIdentifier(PushIdentifierType.fid);
    if (currentFid == null || fid.isEmpty || currentFid == fid) {
      // Do NOT delete the Firebase Installation ID itself; only clear
      // server-sync metadata so a future re-registration uploads cleanly.
      await _store.clearSyncMetadata(markPending: true);
    }
  }

  /// Synchronize the currently persisted identifier for the active [mode].
  ///
  /// Uses timestamp-based duplicate reduction (never permanently skipping an
  /// unchanged FID), single-flight request deduplication, stale-response
  /// rejection, and bounded retry backoff.
  Future<PushSyncResult> syncCurrentIdentifier({
    bool force = false,
    String reason = 'manual',
    int? userIdOverride,
  }) async {
    final type = activeIdentifierType;
    final identifier = await _store.getIdentifier(type);
    if (identifier == null || identifier.trim().isEmpty) {
      await _store.setSyncPending(true);
      return const PushSyncResult(
        status: PushSyncStatus.retryableFailure,
        message: 'No push identifier available yet',
      );
    }

    return syncExplicitIdentifier(
      identifier: identifier.trim(),
      type: type,
      force: force,
      reason: reason,
      userIdOverride: userIdOverride,
    );
  }

  /// Synchronize a specific [identifier] and explicit [type] to the backend.
  Future<PushSyncResult> syncExplicitIdentifier({
    required String identifier,
    required PushIdentifierType type,
    bool force = false,
    String reason = 'explicit',
    int? userIdOverride,
  }) async {
    final trimmed = identifier.trim();
    if (trimmed.isEmpty) {
      return const PushSyncResult(
        status: PushSyncStatus.retryableFailure,
        message: 'Empty push identifier',
      );
    }

    await _store.saveIdentifier(trimmed, type);

    final loggedIn = await _store.isLoggedIn();
    final userId = userIdOverride ?? await _store.getUserId();
    if (!loggedIn || userId == null || userId <= 0) {
      await _store.setSyncPending(true);
      _log(
        '[FCM] Not logged in — saved ${type.storageValue} (${maskPushIdentifier(trimmed)}) as pending sync.',
      );
      return const PushSyncResult(
        status: PushSyncStatus.notLoggedIn,
        message: 'User not authenticated yet',
      );
    }

    if (!force) {
      final syncedId = await _store.getSyncedIdentifier();
      final syncedType = await _store.getSyncedIdentifierType();
      final syncedUserId = await _store.getSyncedUserId();
      final syncedAtMs = await _store.getSyncedAtMs();
      final pending = await _store.isSyncPending();

      final matchesCurrent =
          !pending &&
          syncedId == trimmed &&
          syncedType == type &&
          syncedUserId == userId;

      if (matchesCurrent && syncedAtMs != null) {
        final lastSyncedAt = DateTime.fromMillisecondsSinceEpoch(syncedAtMs);
        final elapsed = _clock().difference(lastSyncedAt);
        if (elapsed < _syncFreshnessWindow) {
          _log(
            '[FCM] Skipping duplicate sync ($reason) for user=$userId within freshness window.',
          );
          return const PushSyncResult(
            status: PushSyncStatus.synced,
            message: 'Already synchronized recently',
          );
        }
      }
    }

    final flightKey = '$_generation|$userId|${type.storageValue}|$trimmed';
    if (_inFlightFuture != null && _inFlightKey == flightKey) {
      _log('[FCM] Coalescing duplicate in-flight sync ($reason).');
      return _inFlightFuture!;
    }

    final callGeneration = _generation;
    _inFlightKey = flightKey;
    final future = _performUpload(
      callGeneration: callGeneration,
      identifier: trimmed,
      type: type,
      userId: userId,
      reason: reason,
    );
    _inFlightFuture = future;

    try {
      return await future;
    } finally {
      if (_inFlightKey == flightKey) {
        _inFlightKey = null;
        _inFlightFuture = null;
      }
    }
  }

  Future<PushSyncResult> _performUpload({
    required int callGeneration,
    required String identifier,
    required PushIdentifierType type,
    required int userId,
    required String reason,
  }) async {
    _log(
      '[FCM] Syncing ${type.storageValue} ${maskPushIdentifier(identifier)} for user=$userId ($reason).',
    );
    final result = await _uploader(
      identifier: identifier,
      type: type,
      userId: userId,
    );

    // Reject stale responses if logout, session expiry, unregister, or
    // identifier/account rotation occurred while the upload was in flight.
    final currentUserId = await _store.getUserId();
    final currentIdentifier = await _store.getIdentifier(type);
    final isStale =
        _disposed ||
        callGeneration != _generation ||
        currentUserId != userId ||
        currentIdentifier != identifier;

    if (isStale) {
      _log(
        '[FCM] Discarded stale sync response for user=$userId (${maskPushIdentifier(identifier)}).',
      );
      return result;
    }

    switch (result.status) {
      case PushSyncStatus.synced:
        _retryAttempt = 0;
        _cancelRetryTimer();
        await _store.saveSyncSuccess(
          identifier: identifier,
          type: type,
          userId: userId,
          syncedAtMs: _clock().millisecondsSinceEpoch,
        );
        _log(
          '[FCM] Confirmed backend sync (${type.storageValue}) for user=$userId.',
        );
      case PushSyncStatus.unauthorized:
        _cancelRetryTimer();
        await _store.setSyncPending(true);
        _log(
          '[FCM] Sync rejected (HTTP ${result.statusCode}); marked pending until session refresh/login.',
        );
      case PushSyncStatus.retryableFailure:
        await _store.setSyncPending(true);
        _scheduleRetry();
        _log(
          '[FCM] Sync failed (${result.message}); marked pending for retry.',
        );
      case PushSyncStatus.notLoggedIn:
        await _store.setSyncPending(true);
    }

    return result;
  }

  void _scheduleRetry() {
    if (_disposed || _retryAttempt >= _retryDelays.length) return;
    _cancelRetryTimer();
    final delay = _retryDelays[_retryAttempt];
    _retryAttempt++;
    _retryTimer = Timer(delay, () {
      if (_disposed) return;
      unawaited(retryPendingSync());
    });
  }

  void _cancelRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// Retry pending synchronization (called on connectivity recovery or app resume).
  Future<void> retryPendingSync({
    bool triggerRegistrationIfMissing = true,
  }) async {
    if (_disposed) return;
    final loggedIn = await _store.isLoggedIn();
    if (!loggedIn) return;

    final pending = await _store.isSyncPending();
    final syncedUserId = await _store.getSyncedUserId();
    final currentUserId = await _store.getUserId();
    final identifier = await _store.getIdentifier(activeIdentifierType);

    if (identifier == null || identifier.trim().isEmpty) {
      if (triggerRegistrationIfMissing) {
        await triggerRegistration();
      }
      return;
    }

    final needsSync =
        pending ||
        syncedUserId == null ||
        (currentUserId != null && syncedUserId != currentUserId);

    if (needsSync) {
      await syncCurrentIdentifier(reason: 'retry_pending');
    }
  }

  /// Synchronize push registration immediately after a user authenticates.
  ///
  /// Handles both pending pre-login registrations and account switching with
  /// the same device FID.
  Future<PushSyncResult> onUserLoggedIn({required int userId}) async {
    _generation++;
    _retryAttempt = 0;
    _cancelRetryTimer();
    attachListeners();

    final existing = await _store.getIdentifier(activeIdentifierType);
    if (existing != null && existing.trim().isNotEmpty) {
      return syncExplicitIdentifier(
        identifier: existing.trim(),
        type: activeIdentifierType,
        force: true,
        reason: 'login',
        userIdOverride: userId,
      );
    }

    // No identifier cached yet: trigger registration (FID arrives on stream;
    // legacy token returns directly and syncs).
    await _store.setSyncPending(true);
    await triggerRegistration();
    final syncedUserId = await _store.getSyncedUserId();
    final pending = await _store.isSyncPending();
    if (!pending && syncedUserId == userId) {
      return const PushSyncResult(
        status: PushSyncStatus.synced,
        message: 'Registration completed and synchronized',
      );
    }
    return const PushSyncResult(
      status: PushSyncStatus.retryableFailure,
      message: 'Registration requested; awaiting identifier callback',
    );
  }

  /// Prepare for account logout before clearing authentication state.
  ///
  /// Invalidates in-flight syncs, cancels retries, clears user-scoped sync
  /// metadata, and calls `unregister()` only when explicit FCM unregistration
  /// is enabled for FID mode. Does NOT delete the Firebase Installation ID.
  Future<void> onUserLoggingOut({bool? unregisterExplicitly}) async {
    await cancelPendingSyncAndClearUserState();

    final shouldUnregister = unregisterExplicitly ?? _unregisterOnLogout;
    if (shouldUnregister && mode == PushRegistrationMode.fid) {
      await unregisterCurrentInstallation();
    }
  }

  /// Invalidate in-flight syncs, cancel retry timers, and clear user-scoped
  /// sync metadata without unregistering from FCM yet.
  Future<void> cancelPendingSyncAndClearUserState() async {
    _generation++;
    _retryAttempt = 0;
    _cancelRetryTimer();
    await _store.clearSyncMetadata(markPending: true);
  }

  /// Complete optional explicit FCM unregistration after backend logout.
  Future<void> finalizeLogoutUnregister({bool? unregisterExplicitly}) async {
    final shouldUnregister = unregisterExplicitly ?? _unregisterOnLogout;
    if (shouldUnregister && mode == PushRegistrationMode.fid) {
      await unregisterCurrentInstallation();
    }
  }

  /// Reset user-scoped sync state when session expires unexpectedly.
  Future<void> onSessionExpired() async {
    _generation++;
    _retryAttempt = 0;
    _cancelRetryTimer();
    await _store.clearSyncMetadata(markPending: true);
  }

  /// Explicitly unregister the current app instance (FID mode only).
  ///
  /// Does not delete the underlying Firebase Installation ID.
  Future<void> unregisterCurrentInstallation() async {
    if (mode != PushRegistrationMode.fid) {
      _log('[FCM] unregister() skipped because active mode is ${mode.name}.');
      return;
    }
    try {
      await _client.unregister();
      _log('[FCM][FID] unregister() completed.');
    } catch (e) {
      _log('[FCM][FID] unregister() error: $e');
    }
  }

  /// Cancel subscriptions and retry timers cleanly.
  Future<void> dispose() async {
    _disposed = true;
    _generation++;
    _cancelRetryTimer();
    await _registeredSub?.cancel();
    await _unregisteredSub?.cancel();
    await _tokenRefreshSub?.cancel();
    _registeredSub = null;
    _unregisteredSub = null;
    _tokenRefreshSub = null;
    _listenersAttached = false;
  }

  void _log(String message) {
    if (_logEnabled) {
      debugPrint(message);
    }
  }
}
