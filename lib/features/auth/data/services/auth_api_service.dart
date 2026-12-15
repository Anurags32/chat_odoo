import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import '../../../../core/config/app_environment.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_error_handler.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/auth_interceptor.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../chat/data/services/attachment_service.dart';
import '../../domain/models/api_user_model.dart';
import '../../domain/models/login_response.dart';

class AuthApiService {
  final DioClient _dioClient;
  final StorageService _storageService;

  AuthApiService({DioClient? dioClient, StorageService? storageService})
    : _dioClient = dioClient ?? DioClient.instance,
      _storageService = storageService ?? StorageService.instance {
    // Register silent re-auth handler for expired tokens / cookies
    AuthInterceptor.onAttemptRefresh = refreshSession;
  }

  // Login
  Future<ApiResponse<LoginResponse>> login({
    required String login,
    required String password,
    String? serverUrl,
    String? database,
  }) async {
    try {
      // 1. Update active config if server or database supplied
      if (serverUrl != null && serverUrl.trim().isNotEmpty) {
        ApiConstants.updateConfig(serverUrl: serverUrl, database: database);
        await _storageService.saveServerConfig(
          serverUrl: ApiConstants.serverUrl,
          database: ApiConstants.database,
        );
      } else if (database != null && database.trim().isNotEmpty) {
        ApiConstants.updateConfig(database: database);
        await _storageService.saveServerConfig(
          serverUrl: ApiConstants.serverUrl,
          database: ApiConstants.database,
        );
      }

      final response = await _dioClient.post(
        ApiConstants.login,
        data: {'login': login, 'password': password},
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final data = response.data as Map<String, dynamic>;
        final errorMsg = ApiErrorHandler.extractBodyMessage(data);
        final result = data['result'];
        if (result is! Map<String, dynamic> ||
            (result['status'] != null &&
                result['status'].toString().toLowerCase() == 'error')) {
          return ApiResponse.error(
            errorMsg ?? 'Invalid credentials or login rejected by server.',
            statusCode: response.statusCode,
          );
        }

        final loginResponse = LoginResponse.fromJson(data);

        // Save token, credentials (for silent background refresh), and user data
        await _storageService.saveToken(loginResponse.sessionToken);
        await _storageService.saveCredentials(login: login, password: password);
        await _storageService.saveUserData(
          userId: loginResponse.userId,
          userName: loginResponse.userName,
          partnerId: loginResponse.partnerId,
          expiryTime: loginResponse.expiryTime,
          email: login.contains('@') ? login : null,
        );

        // Step 1: Authenticate Odoo web session (/web/session/authenticate)
        // for WebSocket Bus, Discuss JSON-RPC routes, and WebRTC (/mail/rtc/*)
        await authenticateOdooSession(
          login: login,
          password: password,
          db: ApiConstants.database,
        );

        // Step 1b: Connect to Odoo WebSocket Bus
        OdooBusService.instance.connect();

        // Step 2: Ensure FCM token is generated and synced with backend (/api/save_fcm_token)
        var fcmToken = await _storageService.getFcmToken();
        if (fcmToken == null || fcmToken.isEmpty) {
          try {
            if (Firebase.apps.isNotEmpty) {
              // ignore: deprecated_member_use
              fcmToken = await FirebaseMessaging.instance.getToken();
              if (fcmToken != null && fcmToken.isNotEmpty) {
                await _storageService.saveFcmToken(fcmToken);
                if (kDebugMode) {
                  debugPrint('==================================================');
                  debugPrint('[FCM] Generated on Login (${fcmToken.length} chars):');
                  debugPrint('[FCM] $fcmToken');
                  debugPrint('==================================================');
                }
              }
            }
          } catch (e) {
            if (kDebugMode) {
              debugPrint('[FCM] Could not generate FCM token on login: $e');
            }
          }
        }

        if (fcmToken != null && fcmToken.isNotEmpty) {
          try {
            if (kDebugMode) {
              debugPrint(
                '[FCM] Syncing FCM token on login -> POST ${ApiConstants.baseUrl}${ApiConstants.saveFcmToken}',
              );
            }
            final fcmResp = await _dioClient.post(
              ApiConstants.saveFcmToken,
              data: {'fcm_token': fcmToken},
            );
            if (kDebugMode) {
              debugPrint(
                '[FCM] Login sync response -> HTTP ${fcmResp.statusCode} | body: ${fcmResp.data}',
              );
            }
          } catch (e) {
            if (kDebugMode) {
              debugPrint('[Auth] Could not sync FCM token on login: $e');
            }
          }
        } else if (kDebugMode) {
          debugPrint('[FCM] WARNING: No FCM token available to send after login.');
        }

        return ApiResponse.success(
          loginResponse,
          message: 'Login successful',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ?? 'Login failed',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(e, fallback: 'Login failed'),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      return ApiResponse.error('An unexpected error occurred: $e');
    }
  }

  /// Attempt silent session renewal using securely stored credentials when a
  /// 401/SessionExpired occurs (also supports background notification reply).
  Future<bool> refreshSession() async {
    try {
      final savedLogin = await _storageService.getSavedLogin();
      final savedPassword = await _storageService.getSavedPassword();
      if (savedLogin == null ||
          savedLogin.isEmpty ||
          savedPassword == null ||
          savedPassword.isEmpty) {
        return false;
      }

      final response = await _dioClient.post(
        ApiConstants.login,
        data: {'login': savedLogin, 'password': savedPassword},
      );
      if (response.statusCode == 200 &&
          response.data is Map<String, dynamic> &&
          response.data['result'] is Map<String, dynamic>) {
        final loginResponse = LoginResponse.fromJson(
          response.data as Map<String, dynamic>,
        );
        await _storageService.saveToken(loginResponse.sessionToken);
        await _storageService.saveUserData(
          userId: loginResponse.userId,
          userName: loginResponse.userName,
          partnerId: loginResponse.partnerId,
          expiryTime: loginResponse.expiryTime,
        );
        await authenticateOdooSession(
          login: savedLogin,
          password: savedPassword,
          db: ApiConstants.database,
        );
        return true;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Auth] Silent session refresh failed: $e');
      }
    }
    return false;
  }

  // Logout
  Future<ApiResponse<void>> logout() async {
    try {
      await OdooBusService.instance.disconnect();
      try {
        await NotificationService.instance.cancelAll();
      } catch (_) {}
      try {
        await AttachmentService.instance.clearCachedAttachments();
      } catch (_) {}

      final response = await _dioClient.post(ApiConstants.logout);
      // Also destroy standard Odoo web session if active
      try {
        await _dioClient.post(
          ApiConstants.sessionDestroy,
          data: {'jsonrpc': '2.0', 'params': {}},
        );
      } catch (_) {}

      await _storageService.clearAll();

      if (response.statusCode == 200) {
        return ApiResponse.success(
          null,
          message: 'Logout successful',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.success(
          null,
          message: 'Signed out locally',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      await _storageService.clearAll();
      return ApiResponse.success(
        null,
        message: ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Signed out locally',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (_) {
      await _storageService.clearAll();
      return ApiResponse.success(null, message: 'Signed out locally');
    }
  }

  // Get Users (with automatic offline cache)
  Future<ApiResponse<UsersResponse>> getUsers() async {
    try {
      final response = await _dioClient.get(ApiConstants.users);

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final data = response.data as Map<String, dynamic>;
        final usersResponse = UsersResponse.fromJson(data);

        // Hydrate current user's avatar & email if present in users list
        final myId = await _storageService.getUserId();
        final myPartnerId = await _storageService.getPartnerId();
        for (final u in usersResponse.users) {
          if ((myId != null && u.id == myId) ||
              (myPartnerId != null && u.partnerId == myPartnerId)) {
            await _storageService.saveUserData(
              userId: u.id,
              userName: u.name,
              partnerId: u.partnerId,
              email: u.email,
              avatar: u.avatar,
            );
            break;
          }
        }

        if (data['users'] is List) {
          await _storageService.cacheContacts(data['users'] as List);
        }

        return ApiResponse.success(
          usersResponse,
          message: 'Users fetched successfully',
          statusCode: response.statusCode,
        );
      } else {
        return await _getCachedUsersFallback(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to fetch users',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return await _getCachedUsersFallback(
        ApiErrorHandler.extractDioMessage(e, fallback: 'Failed to fetch users'),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      return await _getCachedUsersFallback('An unexpected error occurred');
    }
  }

  Future<ApiResponse<UsersResponse>> _getCachedUsersFallback(
    String errorMsg, {
    int? statusCode,
  }) async {
    final cached = await _storageService.getCachedContacts();
    if (cached != null && cached.isNotEmpty) {
      final users = cached
          .whereType<Map>()
          .map((u) => ApiUserModel.fromJson(u.cast<String, dynamic>()))
          .toList();
      return ApiResponse.success(
        UsersResponse(success: true, users: users),
        message: 'Loaded from offline cache',
      );
    }
    return ApiResponse.error(errorMsg, statusCode: statusCode);
  }

  /// Authenticate standard Odoo web session (/web/session/authenticate)
  /// and store `session_id` securely without overwriting `expiryTime`.
  /// If a stale database name fails, automatically retries once against the
  /// configured default database (`discuss_app`) so `partner_id` is hydrated.
  Future<String?> authenticateOdooSession({
    required String login,
    required String password,
    String? db,
  }) async {
    final primaryDb = db ?? ApiConstants.database;
    final defaultDb = AppEnvironmentConfig.current.database;
    final candidates = <String>[
      primaryDb,
      if (defaultDb.isNotEmpty && defaultDb != primaryDb) defaultDb,
    ];

    for (final dbToUse in candidates) {
      try {
        final response = await _dioClient.post(
          ApiConstants.sessionAuthenticate,
          data: {
            'jsonrpc': '2.0',
            'params': {'db': dbToUse, 'login': login, 'password': password},
          },
        );

        String? sessionId;

        if (response.data is Map && response.data['result'] is Map) {
          final result = response.data['result'] as Map;
          sessionId = result['session_id'] as String?;
          final pId = result['partner_id'] is int
              ? result['partner_id'] as int
              : int.tryParse(result['partner_id']?.toString() ?? '');
          final uId = result['uid'] is int
              ? result['uid'] as int
              : int.tryParse(result['uid']?.toString() ?? '');
          final uName = result['name'] as String?;
          final username = result['username'] as String?;
          if (pId != null || uId != null) {
            // NOTE: expiryTime intentionally omitted so valid token expiry is preserved!
            await _storageService.saveUserData(
              userId: uId ?? (await _storageService.getUserId()) ?? 0,
              userName: uName ?? (await _storageService.getUserName()) ?? login,
              partnerId: pId,
              email: (username != null && username.contains('@'))
                  ? username
                  : null,
            );
          }

          if (dbToUse != primaryDb) {
            ApiConstants.updateConfig(database: dbToUse);
            await _storageService.saveServerConfig(
              serverUrl: ApiConstants.serverUrl,
              database: dbToUse,
            );
          }
        } else {
          // Database mismatch or JSON-RPC error -> try fallback DB if available
          continue;
        }

        if (sessionId == null || sessionId.isEmpty) {
          final cookies = response.headers['set-cookie'];
          if (cookies != null) {
            for (final c in cookies) {
              final match = RegExp(r'session_id=([^;]+)').firstMatch(c);
              if (match != null) {
                sessionId = match.group(1);
                break;
              }
            }
          }
        }

        if (sessionId != null && sessionId.isNotEmpty) {
          await _storageService.saveSessionCookie(sessionId);
          if (kDebugMode) {
            debugPrint(
              '[AUTH] Odoo session cookie stored securely (db=$dbToUse).',
            );
          }
          return sessionId;
        } else if (kDebugMode) {
          debugPrint(
            '[AUTH] Warning: session_id not present in authenticate response.',
          );
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint(
            '[AUTH] Error during Odoo session authentication (db=$dbToUse): $e',
          );
        }
      }
    }
    return null;
  }

  /// Hydrate the logged-in user's Odoo `partner_id` from `/web/session/get_session_info`
  /// if it was not persisted yet (e.g. upgraded install with missing `partner_id`).
  Future<int?> hydratePartnerIdIfMissing() async {
    final existing = await _storageService.getPartnerId();
    if (existing != null && existing > 0) return existing;

    try {
      final response = await _dioClient.post(
        ApiConstants.sessionInfo,
        data: {'jsonrpc': '2.0', 'params': {}},
      );
      if (response.statusCode == 200 &&
          response.data is Map &&
          response.data['result'] is Map) {
        final result = response.data['result'] as Map;
        final pId = result['partner_id'] is int
            ? result['partner_id'] as int
            : int.tryParse(result['partner_id']?.toString() ?? '');
        if (pId != null && pId > 0) {
          await _storageService.savePartnerId(pId);
          if (kDebugMode) {
            debugPrint('[AUTH] Hydrated missing partner_id=$pId from session.');
          }
          return pId;
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AUTH] hydratePartnerIdIfMissing warning: $e');
      }
    }
    return null;
  }

  // Save FCM Token to backend database
  Future<ApiResponse<Map<String, dynamic>>> saveFcmToken(
    String fcmToken,
  ) async {
    try {
      final response = await _dioClient.post(
        ApiConstants.saveFcmToken,
        data: {'fcm_token': fcmToken},
      );

      if (response.statusCode == 200 && response.data is Map<String, dynamic>) {
        final map = response.data as Map<String, dynamic>;
        return ApiResponse.success(
          map,
          message:
              map['message']?.toString() ?? 'FCM token updated successfully.',
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse.error(
          ApiErrorHandler.extractBodyMessage(response.data) ??
              'Failed to update FCM token',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to update FCM token',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (_) {
      return ApiResponse.error('An unexpected error occurred');
    }
  }
}
