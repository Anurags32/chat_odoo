import '../../features/chat/domain/models/channel_model.dart';
import 'api_constants.dart';

/// Centralized, security-conscious URL builder for Odoo attachment viewing and downloads.
///
/// Implements the exact backend contract:
///   `{BASE_URL}/web/content/{att.id}?access_token={token}`
///
/// Never logs or exposes raw access tokens.
class AttachmentUrlBuilder {
  AttachmentUrlBuilder._();

  /// Build `{BASE_URL}/web/content/{attachmentId}?access_token={encodedToken}`.
  static String buildAttachmentUrl({
    required int attachmentId,
    required String accessToken,
    String? baseUrl,
    bool download = false,
  }) {
    final normalizedBase = ApiConstants.normalizeServerUrl(
      baseUrl ?? ApiConstants.serverUrl,
    );
    final encodedToken = Uri.encodeQueryComponent(accessToken.trim());
    final suffix = download ? '&download=true' : '';
    return '$normalizedBase/web/content/$attachmentId?access_token=$encodedToken$suffix';
  }

  /// Build session-authenticated `{BASE_URL}/web/content/{attachmentId}` (without token query).
  static String buildSessionAttachmentUrl({
    required int attachmentId,
    String? baseUrl,
    bool download = false,
  }) {
    final normalizedBase = ApiConstants.normalizeServerUrl(
      baseUrl ?? ApiConstants.serverUrl,
    );
    return download
        ? '$normalizedBase/web/content/$attachmentId?download=true'
        : '$normalizedBase/web/content/$attachmentId';
  }

  /// Resolve the primary viewing/download URL for a [MessageAttachment].
  ///
  /// Priority:
  /// 1. If [attachment.id] > 0 and an attachment-level [accessToken] is present
  ///    (either on [attachment.accessToken] or embedded inside [attachment.url]/[attachment.downloadUrl]),
  ///    construct `{BASE_URL}/web/content/{att.id}?access_token={token}`.
  /// 2. If [attachment.id] > 0 and [fallbackAccessToken] (valid auth/backend token) is provided,
  ///    construct `{BASE_URL}/web/content/{att.id}?access_token={fallbackAccessToken}`.
  /// 3. If an explicit relative/absolute URL was returned by backend, normalize against [baseUrl].
  /// 4. Fallback to session-cookie URL `{BASE_URL}/web/content/{att.id}`.
  static String? resolveAttachmentUrl(
    MessageAttachment attachment, {
    String? fallbackAccessToken,
    String? baseUrl,
    bool download = false,
  }) {
    final normalizedBase = ApiConstants.normalizeServerUrl(
      baseUrl ?? ApiConstants.serverUrl,
    );

    final effectiveToken = _resolveAccessToken(
      attachment,
      fallbackAccessToken: fallbackAccessToken,
    );

    if (attachment.id != null && attachment.id! > 0) {
      if (effectiveToken != null && effectiveToken.isNotEmpty) {
        return buildAttachmentUrl(
          attachmentId: attachment.id!,
          accessToken: effectiveToken,
          baseUrl: normalizedBase,
          download: download,
        );
      }
      return buildSessionAttachmentUrl(
        attachmentId: attachment.id!,
        baseUrl: normalizedBase,
        download: download,
      );
    }

    final rawUrl = attachment.downloadUrl?.isNotEmpty == true
        ? attachment.downloadUrl
        : attachment.url;
    if (rawUrl != null && rawUrl.isNotEmpty) {
      final full = (rawUrl.startsWith('http://') || rawUrl.startsWith('https://'))
          ? rawUrl
          : '$normalizedBase${rawUrl.startsWith('/') ? '' : '/'}$rawUrl';
      if (effectiveToken != null &&
          effectiveToken.isNotEmpty &&
          !full.contains('access_token=')) {
        final sep = full.contains('?') ? '&' : '?';
        return '$full${sep}access_token=${Uri.encodeQueryComponent(effectiveToken)}';
      }
      return full;
    }

    return null;
  }

  static String? _resolveAccessToken(
    MessageAttachment attachment, {
    String? fallbackAccessToken,
  }) {
    final direct = attachment.accessToken?.trim();
    if (direct != null && direct.isNotEmpty) return direct;

    final fromDownloadUrl = extractAccessTokenFromUrl(attachment.downloadUrl);
    if (fromDownloadUrl != null && fromDownloadUrl.isNotEmpty) {
      return fromDownloadUrl;
    }

    final fromUrl = extractAccessTokenFromUrl(attachment.url);
    if (fromUrl != null && fromUrl.isNotEmpty) return fromUrl;

    final fallback = fallbackAccessToken?.trim();
    if (fallback != null && fallback.isNotEmpty) return fallback;

    return null;
  }

  /// Extract `access_token` query parameter from a backend-supplied URL if present.
  static String? extractAccessTokenFromUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) return null;
    try {
      final uri = Uri.parse(rawUrl);
      final token = uri.queryParameters['access_token']?.trim();
      if (token != null && token.isNotEmpty) return token;
    } catch (_) {
      final match = RegExp(r'access_token=([^&\s]+)').firstMatch(rawUrl);
      if (match != null) {
        return Uri.decodeQueryComponent(match.group(1)!);
      }
    }
    return null;
  }

  /// Redact `access_token=...` before emitting any diagnostic message so tokens never leak in logs.
  static String redactAccessToken(String input) {
    return input.replaceAllMapped(
      RegExp(r'(access_token=)[^&\s]+', caseSensitive: false),
      (m) => '${m.group(1)}***',
    );
  }
}
