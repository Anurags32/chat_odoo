import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../storage/storage_service.dart';
import 'api_error_handler.dart';
import 'attachment_url_builder.dart';

/// Broadcasts session-expiration events so the app can redirect to Login once.
class SessionEvents {
  SessionEvents._();
  static final _controller = StreamController<String>.broadcast();
  static Stream<String> get onSessionExpired => _controller.stream;

  static void notifyExpired([
    String reason = 'Your session has expired. Please sign in again.',
  ]) {
    if (!_controller.isClosed) {
      _controller.add(reason);
    }
  }
}

class AuthInterceptor extends Interceptor {
  static bool _handlingExpiry = false;

  /// Optional silent session refresh callback registered by AuthApiService.
  static Future<bool> Function()? onAttemptRefresh;

  bool _isAuthRoute(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('/login') ||
        lower.endsWith('/logout') ||
        lower.contains('/web/session/authenticate') ||
        lower.contains('/web/database/list');
  }

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final token = await StorageService.instance.getToken();
    final sessionCookie = await StorageService.instance.getSessionCookie();

    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }

    if (sessionCookie != null && sessionCookie.isNotEmpty) {
      options.headers['Cookie'] = 'session_id=$sessionCookie';
    }

    if (kDebugMode) {
      debugPrint(
        '[HTTP] ${options.method} ${AttachmentUrlBuilder.redactAccessToken(options.path)}',
      );
    }
    super.onRequest(options, handler);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    // Capture refreshed Odoo session_id cookie if rotated by server
    final setCookies = response.headers['set-cookie'];
    if (setCookies != null) {
      for (final c in setCookies) {
        final match = RegExp(r'session_id=([^;]+)').firstMatch(c);
        final sid = match?.group(1);
        if (sid != null && sid.isNotEmpty) {
          StorageService.instance.saveSessionCookie(sid);
          break;
        }
      }
    }

    if (kDebugMode) {
      debugPrint(
        '[HTTP] ${response.statusCode} ${AttachmentUrlBuilder.redactAccessToken(response.requestOptions.path)}',
      );
    }

    // Detect Odoo JSON-RPC SessionExpired returned inside an HTTP 200 payload
    if (!_isAuthRoute(response.requestOptions.path) &&
        ApiErrorHandler.isOdooSessionExpired(response.data)) {
      _triggerSessionExpired();
    }

    super.onResponse(response, handler);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final statusCode = err.response?.statusCode;
    if (kDebugMode) {
      debugPrint(
        '[HTTP ERROR] ${statusCode ?? err.type.name} ${AttachmentUrlBuilder.redactAccessToken(err.requestOptions.path)}',
      );
    }

    final isRetry = err.requestOptions.extra['_auth_retried'] == true;
    if (statusCode == 401 && !_isAuthRoute(err.requestOptions.path) && !isRetry) {
      final refreshed = await _trySilentRefresh();
      if (refreshed) {
        try {
          final opts = err.requestOptions;
          opts.extra['_auth_retried'] = true;
          final token = await StorageService.instance.getToken();
          final cookie = await StorageService.instance.getSessionCookie();
          if (token != null && token.isNotEmpty) {
            opts.headers['Authorization'] = 'Bearer $token';
          }
          if (cookie != null && cookie.isNotEmpty) {
            opts.headers['Cookie'] = 'session_id=$cookie';
          }
          final retryDio = Dio(
            BaseOptions(
              baseUrl: opts.baseUrl,
              connectTimeout: opts.connectTimeout,
              receiveTimeout: opts.receiveTimeout,
              sendTimeout: opts.sendTimeout,
            ),
          );
          final retryResponse = await retryDio.fetch(opts);
          handler.resolve(retryResponse);
          return;
        } catch (_) {
          // Fall through to normal session expiration handling
        }
      }
      _triggerSessionExpired();
    }

    super.onError(err, handler);
  }

  Future<bool> _trySilentRefresh() async {
    if (_handlingExpiry || onAttemptRefresh == null) return false;
    _handlingExpiry = true;
    try {
      return await onAttemptRefresh!();
    } catch (_) {
      return false;
    } finally {
      _handlingExpiry = false;
    }
  }

  void _triggerSessionExpired() {
    if (_handlingExpiry) return;
    _handlingExpiry = true;
    SessionEvents.notifyExpired();
    Future.delayed(const Duration(seconds: 3), () {
      _handlingExpiry = false;
    });
  }
}
