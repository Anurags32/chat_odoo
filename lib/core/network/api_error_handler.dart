import 'package:dio/dio.dart';

/// Centralized, null-safe API error extraction for Odoo REST & JSON-RPC responses.
class ApiErrorHandler {
  ApiErrorHandler._();

  /// Extract a user-friendly error message from any [DioException] without
  /// throwing when `response.data` is an HTML error page, list, or null.
  static String extractDioMessage(
    DioException error, {
    String fallback = 'Network error occurred',
  }) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Connection timed out. Please check your internet and try again.';
      case DioExceptionType.connectionError:
        return 'Unable to reach Odoo server. Check your connection or server URL.';
      case DioExceptionType.cancel:
        return 'Request cancelled.';
      case DioExceptionType.badCertificate:
        return 'SSL certificate verification failed for the Odoo server.';
      case DioExceptionType.badResponse:
      case DioExceptionType.unknown:
        break;
    }

    final statusCode = error.response?.statusCode;
    final parsed = extractBodyMessage(error.response?.data);
    if (parsed != null && parsed.isNotEmpty) {
      return parsed;
    }

    if (statusCode == 401) {
      return 'Your session has expired. Please sign in again.';
    }
    if (statusCode == 403) {
      return 'You do not have permission to perform this action.';
    }
    if (statusCode == 404) {
      return 'Requested Odoo endpoint was not found.';
    }
    if (statusCode != null && statusCode >= 500) {
      return 'Odoo server error ($statusCode). Please try again shortly.';
    }

    return fallback;
  }

  /// Safely inspect a response body (Odoo JSON-RPC error, custom `/api` JSON,
  /// or HTML gateway error) and return a concise message if available.
  static String? extractBodyMessage(dynamic data) {
    if (data == null) return null;

    if (data is Map) {
      // Standard Odoo JSON-RPC error shape:
      // { "error": { "message": "...", "data": { "message": "..." } } }
      final err = data['error'];
      if (err is Map) {
        final errData = err['data'];
        if (errData is Map && errData['message'] is String) {
          final msg = (errData['message'] as String).trim();
          if (msg.isNotEmpty) return msg;
        }
        if (err['message'] is String && (err['message'] as String).trim().isNotEmpty) {
          return (err['message'] as String).trim();
        }
      } else if (err is String && err.trim().isNotEmpty) {
        return err.trim();
      }

      if (data['message'] is String && (data['message'] as String).trim().isNotEmpty) {
        return (data['message'] as String).trim();
      }

      final result = data['result'];
      if (result is Map) {
        if (result['error'] is String && (result['error'] as String).trim().isNotEmpty) {
          return (result['error'] as String).trim();
        }
        if (result['message'] is String && (result['message'] as String).trim().isNotEmpty) {
          return (result['message'] as String).trim();
        }
      }
    }

    if (data is String) {
      final lower = data.toLowerCase();
      if (lower.contains('err_ngrok') || lower.contains('ngrok')) {
        return 'Odoo server tunnel is offline. Please verify the server URL.';
      }
      if (lower.contains('<html') || lower.contains('<!doctype')) {
        return 'Server returned an unexpected HTML response.';
      }
      final trimmed = data.trim();
      if (trimmed.isNotEmpty && trimmed.length < 200) {
        return trimmed;
      }
    }

    return null;
  }

  /// True when an HTTP response body looks like an Odoo JSON-RPC SessionExpired error.
  static bool isOdooSessionExpired(dynamic data, {int? statusCode}) {
    if (statusCode == 401) return true;
    if (data is Map) {
      final err = data['error'];
      if (err is Map) {
        final code = err['code'];
        final message = (err['message'] ?? '').toString().toLowerCase();
        final name = (err['data'] is Map ? err['data']['name'] : '').toString().toLowerCase();
        if (code == 100 ||
            message.contains('session expired') ||
            name.contains('sessionexpiredexception')) {
          return true;
        }
      }
    }
    return false;
  }
}
