import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/core/config/app_environment.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/core/storage/storage_service.dart';
import 'package:nspl_odoo/features/call/data/services/push_registration_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeMessagingClient implements MessagingRegistrationClient {
  final StreamController<String> registeredCtrl =
      StreamController<String>.broadcast();
  final StreamController<String> unregisteredCtrl =
      StreamController<String>.broadcast();
  final StreamController<String> tokenRefreshCtrl =
      StreamController<String>.broadcast();

  final List<String> callLog = [];
  int registerCount = 0;
  int unregisterCount = 0;
  int getTokenCount = 0;
  int deleteTokenCount = 0;
  int getApnsTokenCount = 0;
  int requestPermissionCount = 0;

  bool registeredListenerWasActiveAtRegister = false;
  int registeredListenerAttachCount = 0;
  int unregisteredListenerAttachCount = 0;
  int tokenRefreshListenerAttachCount = 0;

  String? tokenToReturn = 'legacy_fcm_token_value_123456';
  List<String?> apnsSequence = ['apns_hex_token_abcdef'];
  AuthorizationStatus authStatus = AuthorizationStatus.authorized;
  AuthorizationStatus permissionResult = AuthorizationStatus.authorized;
  Object? registerError;
  Object? unregisterError;
  Object? apnsError;

  @override
  Stream<String> get onRegistered {
    registeredListenerAttachCount++;
    return registeredCtrl.stream;
  }

  @override
  Stream<String> get onUnregistered {
    unregisteredListenerAttachCount++;
    return unregisteredCtrl.stream;
  }

  @override
  Stream<String> get onTokenRefresh {
    tokenRefreshListenerAttachCount++;
    return tokenRefreshCtrl.stream;
  }

  @override
  Future<void> register() async {
    callLog.add('register');
    registerCount++;
    registeredListenerWasActiveAtRegister = registeredCtrl.hasListener;
    if (registerError != null) throw registerError!;
  }

  @override
  Future<void> unregister() async {
    callLog.add('unregister');
    unregisterCount++;
    if (unregisterError != null) throw unregisterError!;
  }

  @override
  Future<String?> getAPNSToken() async {
    callLog.add('getAPNSToken');
    final idx = getApnsTokenCount++;
    if (apnsError != null) throw apnsError!;
    if (idx < apnsSequence.length) return apnsSequence[idx];
    return apnsSequence.isEmpty ? null : apnsSequence.last;
  }

  @override
  Future<AuthorizationStatus> getAuthorizationStatus() async {
    callLog.add('getAuthorizationStatus');
    return authStatus;
  }

  @override
  Future<AuthorizationStatus> requestNotificationPermission() async {
    callLog.add('requestPermission');
    requestPermissionCount++;
    authStatus = permissionResult;
    return permissionResult;
  }

  @override
  Future<String?> getToken() async {
    callLog.add('getToken');
    getTokenCount++;
    return tokenToReturn;
  }

  @override
  Future<void> deleteToken() async {
    callLog.add('deleteToken');
    deleteTokenCount++;
  }

  Future<void> dispose() async {
    await registeredCtrl.close();
    await unregisteredCtrl.close();
    await tokenRefreshCtrl.close();
  }
}

class _InMemoryPushStore implements PushRegistrationStore {
  String? legacyToken;
  String? fid;
  PushIdentifierType? identifierType;
  bool loggedIn = false;
  int? userId;
  String? syncedIdentifier;
  PushIdentifierType? syncedIdentifierType;
  int? syncedUserId;
  int? syncedAtMs;
  bool syncPending = false;

  @override
  Future<void> saveIdentifier(
    String identifier,
    PushIdentifierType type,
  ) async {
    switch (type) {
      case PushIdentifierType.fid:
        fid = identifier;
      case PushIdentifierType.fcmToken:
        legacyToken = identifier;
    }
    identifierType = type;
  }

  @override
  Future<String?> getIdentifier(PushIdentifierType type) async {
    switch (type) {
      case PushIdentifierType.fid:
        return fid;
      case PushIdentifierType.fcmToken:
        return legacyToken;
    }
  }

  @override
  Future<PushIdentifierType?> getStoredIdentifierType() async => identifierType;

  @override
  Future<bool> isLoggedIn() async => loggedIn;

  @override
  Future<int?> getUserId() async => userId;

  @override
  Future<String?> getSyncedIdentifier() async => syncedIdentifier;

  @override
  Future<PushIdentifierType?> getSyncedIdentifierType() async =>
      syncedIdentifierType;

  @override
  Future<int?> getSyncedUserId() async => syncedUserId;

  @override
  Future<int?> getSyncedAtMs() async => syncedAtMs;

  @override
  Future<bool> isSyncPending() async => syncPending;

  @override
  Future<void> setSyncPending(bool pending) async {
    syncPending = pending;
  }

  @override
  Future<void> saveSyncSuccess({
    required String identifier,
    required PushIdentifierType type,
    required int userId,
    required int syncedAtMs,
  }) async {
    syncedIdentifier = identifier;
    syncedIdentifierType = type;
    syncedUserId = userId;
    this.syncedAtMs = syncedAtMs;
    syncPending = false;
  }

  @override
  Future<void> clearSyncMetadata({required bool markPending}) async {
    syncedIdentifier = null;
    syncedIdentifierType = null;
    syncedUserId = null;
    syncedAtMs = null;
    syncPending = markPending;
  }
}

class _UploadCall {
  _UploadCall(this.identifier, this.type, this.userId);
  final String identifier;
  final PushIdentifierType type;
  final int userId;
}

class _MockHttpAdapter implements HttpClientAdapter {
  _MockHttpAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  Map<String, dynamic>? lastJsonBody;
  String? lastPath;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastPath = options.path;
    if (options.data is Map) {
      lastJsonBody = (options.data as Map).cast<String, dynamic>();
    }
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _flushMicrotasks([int ticks = 8]) async {
  for (var i = 0; i < ticks; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FCM FID Registration & Synchronization Migration Tests', () {
    test(
      '1 & 2 & 6. Successful FID registration attaches listeners before register() and syncs with backend',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 101;
        final uploads = <_UploadCall>[];
        final now = DateTime.utc(2026, 12, 20, 12, 0);

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          clock: () => now,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploads.add(_UploadCall(identifier, type, userId));
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        expect(client.registerCount, 1);
        expect(client.registeredListenerWasActiveAtRegister, isTrue);
        expect(client.getTokenCount, 0);
        expect(client.deleteTokenCount, 0);
        expect(client.tokenRefreshListenerAttachCount, 0);

        client.registeredCtrl.add('fid_abcdefghijklmnopqrst');
        await _flushMicrotasks();

        expect(store.fid, 'fid_abcdefghijklmnopqrst');
        expect(store.legacyToken, isNull);
        expect(store.identifierType, PushIdentifierType.fid);
        expect(store.syncedIdentifier, 'fid_abcdefghijklmnopqrst');
        expect(store.syncedIdentifierType, PushIdentifierType.fid);
        expect(store.syncedUserId, 101);
        expect(store.syncedAtMs, now.millisecondsSinceEpoch);
        expect(store.syncPending, isFalse);
        expect(uploads.length, 1);
        expect(uploads.first.type, PushIdentifierType.fid);
        expect(uploads.first.userId, 101);
      },
    );

    test(
      '3. Duplicate listener prevention across repeated initialize calls',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 7;
        var uploadCount = 0;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploadCount++;
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        manager.attachListeners();
        manager.attachListeners();
        await manager.initializeAndRegister();
        await manager.initializeAndRegister();

        expect(client.registeredListenerAttachCount, 1);
        expect(client.unregisteredListenerAttachCount, 1);

        client.registeredCtrl.add('fid_single_delivery_01');
        await _flushMicrotasks();
        expect(uploadCount, 1);
      },
    );

    test(
      '4. Repeated registration callbacks deduplicate inside freshness window and re-sync after expiry',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 12;
        var now = DateTime.utc(2026, 12, 20, 8, 0);
        var uploadCount = 0;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          syncFreshnessWindow: const Duration(hours: 24),
          clock: () => now,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploadCount++;
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        client.registeredCtrl.add('fid_repeat_0000000001');
        await _flushMicrotasks();
        expect(uploadCount, 1);

        // Repeat 2 hours later -> skipped inside 24h freshness window
        now = now.add(const Duration(hours: 2));
        client.registeredCtrl.add('fid_repeat_0000000001');
        await _flushMicrotasks();
        expect(uploadCount, 1);

        // Repeat 25 hours later -> re-synchronized (never permanently skipped)
        now = now.add(const Duration(hours: 23));
        client.registeredCtrl.add('fid_repeat_0000000001');
        await _flushMicrotasks();
        expect(uploadCount, 2);
      },
    );

    test(
      '5. FID rotation updates storage and triggers backend sync immediately',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 22;
        final uploads = <String>[];

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploads.add(identifier);
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        client.registeredCtrl.add('fid_original_000000001');
        await _flushMicrotasks();
        client.registeredCtrl.add('fid_rotated_0000000002');
        await _flushMicrotasks();

        expect(uploads, ['fid_original_000000001', 'fid_rotated_0000000002']);
        expect(store.fid, 'fid_rotated_0000000002');
        expect(store.syncedIdentifier, 'fid_rotated_0000000002');
      },
    );

    test(
      '7 & 8. Failed backend synchronization marks pending and retries with bounded backoff',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 33;
        var attempts = 0;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          retryDelays: const [
            Duration(milliseconds: 15),
            Duration(milliseconds: 30),
          ],
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                attempts++;
                if (attempts < 2) {
                  return const PushSyncResult(
                    status: PushSyncStatus.retryableFailure,
                    statusCode: 503,
                    message: 'Service unavailable',
                  );
                }
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        client.registeredCtrl.add('fid_retry_00000000001');
        await _flushMicrotasks();

        expect(attempts, 1);
        expect(store.syncPending, isTrue);
        expect(store.syncedIdentifier, isNull);

        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(attempts, 2);
        expect(store.syncPending, isFalse);
        expect(store.syncedIdentifier, 'fid_retry_00000000001');
      },
    );

    test(
      '9 & 10. Registration before login stores pending FID and syncs after login',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()..loggedIn = false;
        final uploads = <_UploadCall>[];

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploads.add(_UploadCall(identifier, type, userId));
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        client.registeredCtrl.add('fid_prelogin_000000001');
        await _flushMicrotasks();

        expect(uploads, isEmpty);
        expect(store.fid, 'fid_prelogin_000000001');
        expect(store.syncPending, isTrue);

        // User logs in
        store.loggedIn = true;
        store.userId = 55;
        final loginSync = await manager.onUserLoggedIn(userId: 55);
        expect(loginSync.isSuccess, isTrue);
        expect(uploads.length, 1);
        expect(uploads.first.identifier, 'fid_prelogin_000000001');
        expect(uploads.first.userId, 55);
        expect(store.syncPending, isFalse);
      },
    );

    test(
      '11. Logout cleanup clears user sync state, preserves FID, and gates unregister()',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 88;

        final managerDefault = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          unregisterOnLogout: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await managerDefault.dispose();
          await client.dispose();
        });

        await managerDefault.initializeAndRegister();
        client.registeredCtrl.add('fid_logout_00000000001');
        await _flushMicrotasks();
        expect(store.syncedUserId, 88);

        await managerDefault.onUserLoggingOut();
        expect(client.unregisterCount, 0);
        expect(client.deleteTokenCount, 0);
        expect(store.syncedUserId, isNull);
        expect(store.syncedIdentifier, isNull);
        expect(store.syncPending, isTrue);
        expect(store.fid, 'fid_logout_00000000001');

        // Explicit unregister enabled calls unregister() and onUnregistered clears sync metadata
        await managerDefault.onUserLoggingOut(unregisterExplicitly: true);
        expect(client.unregisterCount, 1);
        client.unregisteredCtrl.add('fid_logout_00000000001');
        await _flushMicrotasks();
        expect(store.fid, 'fid_logout_00000000001');
        expect(store.syncPending, isTrue);
      },
    );

    test(
      '12 & 13. Account switching with the same FID forces sync for the new user',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 1;
        final uploads = <_UploadCall>[];
        final fixedNow = DateTime.utc(2026, 12, 20, 12, 0);

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          clock: () => fixedNow,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploads.add(_UploadCall(identifier, type, userId));
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        client.registeredCtrl.add('fid_shared_device_0001');
        await _flushMicrotasks();

        await manager.onUserLoggingOut();
        store.loggedIn = true;
        store.userId = 2;
        await manager.onUserLoggedIn(userId: 2);

        expect(uploads.length, 2);
        expect(uploads[0].userId, 1);
        expect(uploads[1].userId, 2);
        expect(uploads[0].identifier, uploads[1].identifier);
        expect(store.syncedUserId, 2);
      },
    );

    test(
      '14. Duplicate concurrent API requests are coalesced (single-flight)',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 9;
        final completer = Completer<PushSyncResult>();
        var uploadCalls = 0;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader: ({required identifier, required type, required userId}) {
            uploadCalls++;
            return completer.future;
          },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        final f1 = manager.syncExplicitIdentifier(
          identifier: 'fid_singleflight_00001',
          type: PushIdentifierType.fid,
        );
        final f2 = manager.syncExplicitIdentifier(
          identifier: 'fid_singleflight_00001',
          type: PushIdentifierType.fid,
        );
        await _flushMicrotasks();
        expect(uploadCalls, 1);

        completer.complete(
          const PushSyncResult(status: PushSyncStatus.synced, statusCode: 200),
        );
        final results = await Future.wait([f1, f2]);
        expect(results[0].isSuccess, isTrue);
        expect(results[1].isSuccess, isTrue);
        expect(uploadCalls, 1);
      },
    );

    test(
      '15. iOS APNs token temporarily unavailable uses bounded retries and never loops forever',
      () async {
        final client = _FakeMessagingClient()
          ..apnsSequence = [null, null, 'apns_ready_token_123'];
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 15;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: true,
          apnsRetryDelays: const [
            Duration(milliseconds: 5),
            Duration(milliseconds: 5),
            Duration(milliseconds: 5),
          ],
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        expect(client.getApnsTokenCount, 3);
        expect(client.registerCount, 1);

        // Permanently null APNs terminates after bounded attempts (1 + delays.length = 3)
        final nullClient = _FakeMessagingClient()..apnsSequence = [null];
        final legacyNullManager = PushRegistrationManager(
          mode: PushRegistrationMode.legacyToken,
          client: nullClient,
          store: _InMemoryPushStore(),
          isIOS: true,
          apnsRetryDelays: const [
            Duration(milliseconds: 2),
            Duration(milliseconds: 2),
          ],
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await legacyNullManager.dispose();
          await nullClient.dispose();
        });

        final token = await legacyNullManager.triggerRegistration();
        expect(token, isNull);
        expect(nullClient.getApnsTokenCount, 3);
        expect(nullClient.getTokenCount, 0);
      },
    );

    test(
      '16. Notification permission denied does not crash or re-prompt repeatedly',
      () async {
        final client = _FakeMessagingClient()
          ..authStatus = AuthorizationStatus.denied;
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 16;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister(checkPermissions: true);
        expect(client.requestPermissionCount, 0);
        expect(client.registeredListenerWasActiveAtRegister, isTrue);
      },
    );

    test(
      '17. Expired authentication session (401) marks pending and stops retry loop',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 17;
        var attempts = 0;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          retryDelays: const [Duration(milliseconds: 10)],
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                attempts++;
                return const PushSyncResult(
                  status: PushSyncStatus.unauthorized,
                  statusCode: 401,
                  message: 'Unauthorized',
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        client.registeredCtrl.add('fid_unauth_00000000001');
        await _flushMicrotasks();
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(attempts, 1);
        expect(store.syncPending, isTrue);
        expect(store.syncedIdentifier, isNull);
      },
    );

    test(
      '18. Application restart with pending synchronization retries persisted FID automatically',
      () async {
        final sharedStore = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 18
          ..fid = 'fid_persisted_restart1'
          ..identifierType = PushIdentifierType.fid
          ..syncPending = true;

        final client = _FakeMessagingClient();
        final uploads = <_UploadCall>[];
        final restartedManager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: sharedStore,
          isIOS: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                uploads.add(_UploadCall(identifier, type, userId));
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await restartedManager.dispose();
          await client.dispose();
        });

        await restartedManager.initializeAndRegister();
        await _flushMicrotasks();

        expect(uploads.length, 1);
        expect(uploads.first.identifier, 'fid_persisted_restart1');
        expect(uploads.first.type, PushIdentifierType.fid);
        expect(sharedStore.syncPending, isFalse);
        expect(sharedStore.syncedUserId, 18);
      },
    );

    test(
      '19. Legacy FCM token and FID storage stay strictly separated with explicit type metadata',
      () async {
        SharedPreferences.setMockInitialValues({});
        await StorageService.init();
        final store = StorageServicePushStore();

        // Intentionally use counter-intuitive lengths to verify we never infer
        // identifier type from string length or format.
        const longFid =
            'fid_value_intentionally_longer_than_standard_fcm_token_for_testing_1234567890_abcdefghijklmnopqrstuvwxyz';
        const shortLegacyToken = 'short_legacy_22_chars!';

        await store.saveIdentifier(
          shortLegacyToken,
          PushIdentifierType.fcmToken,
        );
        await store.saveIdentifier(longFid, PushIdentifierType.fid);

        expect(await StorageService.instance.getFcmToken(), shortLegacyToken);
        expect(await StorageService.instance.getPushFid(), longFid);
        expect(await store.getStoredIdentifierType(), PushIdentifierType.fid);
        expect(
          await store.getIdentifier(PushIdentifierType.fcmToken),
          shortLegacyToken,
        );
        expect(await store.getIdentifier(PushIdentifierType.fid), longFid);

        // clearAll preserves device identifiers while resetting user sync state
        await StorageService.instance.savePushSyncSuccess(
          identifier: longFid,
          identifierType: PushIdentifierType.fid.storageValue,
          userId: 42,
          syncedAtMs: 12345,
        );
        await StorageService.instance.clearAll();
        expect(await StorageService.instance.getFcmToken(), shortLegacyToken);
        expect(await StorageService.instance.getPushFid(), longFid);
        expect(await StorageService.instance.getPushSyncedUserId(), isNull);
        expect(await StorageService.instance.isPushSyncPending(), isTrue);
      },
    );

    test(
      '20. Stale asynchronous upload response cannot overwrite newer account sync state',
      () async {
        final client = _FakeMessagingClient();
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 100;
        final userACompleter = Completer<PushSyncResult>();
        final userBCompleter = Completer<PushSyncResult>();
        var callIndex = 0;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.fid,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader: ({required identifier, required type, required userId}) {
            callIndex++;
            if (callIndex == 1) return userACompleter.future;
            return userBCompleter.future;
          },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        final userAFuture = manager.syncExplicitIdentifier(
          identifier: 'fid_stale_race_000001',
          type: PushIdentifierType.fid,
        );
        await _flushMicrotasks();

        // Logout & switch to User B while User A's HTTP request is still in flight
        await manager.cancelPendingSyncAndClearUserState();
        store.loggedIn = true;
        store.userId = 200;
        final userBFuture = manager.onUserLoggedIn(userId: 200);
        await _flushMicrotasks();

        // User A's stale HTTP 200 arrives late while User B is still in flight
        // -> MUST NOT write User A's syncedUserId or clear syncPending!
        userACompleter.complete(
          const PushSyncResult(status: PushSyncStatus.synced, statusCode: 200),
        );
        await userAFuture;
        expect(store.syncedUserId, isNull);
        expect(store.syncPending, isTrue);

        // User B then succeeds -> persists User B cleanly
        userBCompleter.complete(
          const PushSyncResult(status: PushSyncStatus.synced, statusCode: 200),
        );
        await userBFuture;
        expect(store.syncedUserId, 200);
        expect(store.syncedIdentifier, 'fid_stale_race_000001');
        expect(store.syncPending, isFalse);
      },
    );

    test(
      'Legacy mode never invokes FID APIs and preserves fcm_token payload',
      () async {
        final client = _FakeMessagingClient()
          ..tokenToReturn = 'classic_legacy_token_xyz';
        final store = _InMemoryPushStore()
          ..loggedIn = true
          ..userId = 44;

        final manager = PushRegistrationManager(
          mode: PushRegistrationMode.legacyToken,
          client: client,
          store: store,
          isIOS: false,
          logEnabled: false,
          uploader:
              ({required identifier, required type, required userId}) async {
                return const PushSyncResult(
                  status: PushSyncStatus.synced,
                  statusCode: 200,
                );
              },
        );
        addTearDown(() async {
          await manager.dispose();
          await client.dispose();
        });

        await manager.initializeAndRegister();
        expect(client.registerCount, 0);
        expect(client.unregisterCount, 0);
        expect(client.registeredListenerAttachCount, 0);
        expect(client.getTokenCount, 1);
        expect(client.tokenRefreshListenerAttachCount, 1);
        expect(store.legacyToken, 'classic_legacy_token_xyz');
        expect(store.fid, isNull);
      },
    );

    test(
      'uploadIdentifierWithDio respects configured field and identifier_type flag',
      () async {
        final adapter = _MockHttpAdapter((options) {
          return ResponseBody.fromString(
            jsonEncode({'success': true}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
        final dio = Dio(BaseOptions(baseUrl: 'https://mock.odoo.local/api'))
          ..httpClientAdapter = adapter;
        final dioClient = DioClient.withDio(dio);

        final defaultRes =
            await PushRegistrationManager.uploadIdentifierWithDio(
              dioClient: dioClient,
              identifier: 'fid_value_123456789012',
              type: PushIdentifierType.fid,
            );
        expect(defaultRes.isSuccess, isTrue);
        expect(adapter.lastPath, '/save_fcm_token');
        expect(adapter.lastJsonBody, {'fcm_token': 'fid_value_123456789012'});

        final optInRes = await PushRegistrationManager.uploadIdentifierWithDio(
          dioClient: dioClient,
          identifier: 'fid_value_123456789012',
          type: PushIdentifierType.fid,
          tokenFieldOverride: 'fid',
          includeIdentifierTypeOverride: true,
        );
        expect(optInRes.isSuccess, isTrue);
        expect(adapter.lastJsonBody, {
          'fid': 'fid_value_123456789012',
          'identifier_type': 'fid',
        });
      },
    );

    test('maskPushIdentifier never leaks full FID or token strings', () {
      const fid = 'dK8xP9mQ2vR5tW1yZ4bN7c';
      final masked = maskPushIdentifier(fid);
      expect(masked, isNot(contains(fid)));
      expect(masked, contains('len=22'));
      expect(maskPushIdentifier(''), '<empty>');
      expect(maskPushIdentifier('short'), '*** (len=5)');
    });
  });
}
