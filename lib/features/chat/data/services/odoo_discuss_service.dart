import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_error_handler.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/utils/html_utils.dart';
import '../../domain/models/channel_model.dart';

/// Standard Odoo 18 Discuss JSON-RPC Service.
///
/// Uses official Odoo 18 `mail` / `discuss` controllers authenticated via
/// the active `session_id` cookie, preserving full compatibility with Odoo's
/// native access rights, record rules, and Bus broadcast infrastructure.
class OdooDiscussService {
  final DioClient _dioClient;

  OdooDiscussService({DioClient? dioClient})
    : _dioClient = dioClient ?? DioClient.instance;

  Future<ApiResponse<dynamic>> _jsonRpc(
    String url,
    Map<String, dynamic> params, {
    String fallbackError = 'Request failed',
  }) async {
    try {
      final response = await _dioClient.post(
        url,
        data: {'jsonrpc': '2.0', 'params': params},
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is Map && data['error'] != null) {
          return ApiResponse.error(
            ApiErrorHandler.extractBodyMessage(data) ?? fallbackError,
            statusCode: response.statusCode,
          );
        }
        final result = data is Map ? data['result'] : data;
        return ApiResponse.success(result, statusCode: response.statusCode);
      }
      return ApiResponse.error(
        ApiErrorHandler.extractBodyMessage(response.data) ?? fallbackError,
        statusCode: response.statusCode,
      );
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(e, fallback: fallbackError),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[OdooDiscuss] $url error: $e');
      return ApiResponse.error(fallbackError);
    }
  }

  /// Add or remove an emoji reaction on a `mail.message` (Odoo 18 standard).
  Future<ApiResponse<void>> toggleReaction({
    required int messageId,
    required String emoji,
    required bool add,
  }) async {
    final res = await _jsonRpc(
      ApiConstants.mailMessageReaction,
      {
        'message_id': messageId,
        'content': emoji,
        'action': add ? 'add' : 'remove',
      },
      fallbackError: 'Unable to update reaction',
    );
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Unable to update reaction');
  }

  /// Notify typing status on a `discuss.channel` (Odoo 18 standard).
  Future<void> notifyTyping({
    required int channelId,
    required bool isTyping,
  }) async {
    if (channelId <= 0) return;
    await _jsonRpc(
      ApiConstants.discussNotifyTyping,
      {'channel_id': channelId, 'is_typing': isTyping},
      fallbackError: 'Typing notification failed',
    );
  }

  /// Mark channel messages as read up to [lastMessageId] (Odoo 18 standard).
  Future<ApiResponse<void>> markAsRead({
    required int channelId,
    required int lastMessageId,
  }) async {
    if (channelId <= 0 || lastMessageId <= 0) {
      return ApiResponse.error('Invalid channel or message ID');
    }
    var res = await _jsonRpc(
      ApiConstants.discussMarkAsRead,
      {
        'channel_id': channelId,
        'last_message_id': lastMessageId,
        'sync': true,
      },
      fallbackError: 'Failed to mark messages as read',
    );
    if (!res.success && res.statusCode == 404) {
      // Fallback for Odoo 17 route name
      res = await _jsonRpc(
        ApiConstants.discussSetLastSeen,
        {'channel_id': channelId, 'last_message_id': lastMessageId},
        fallbackError: 'Failed to mark messages as read',
      );
    }
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Failed to mark messages as read');
  }

  /// Fetch paginated older messages before [beforeMessageId] (Odoo 18 standard).
  Future<ApiResponse<List<ChatMessageModel>>> fetchOlderMessages({
    required int channelId,
    required int beforeMessageId,
    int limit = 30,
  }) async {
    final res = await _jsonRpc(
      ApiConstants.discussChannelMessages,
      {
        'channel_id': channelId,
        'before': beforeMessageId,
        'limit': limit,
      },
      fallbackError: 'Failed to load older messages',
    );
    if (!res.success) {
      return ApiResponse.error(
        res.message ?? 'Failed to load older messages',
        statusCode: res.statusCode,
      );
    }

    final result = res.data;
    final parsed = <ChatMessageModel>[];

    if (result is Map) {
      final data = result['data'] is Map ? result['data'] as Map : result;
      final partners = <int, Map<String, dynamic>>{};
      if (data['res.partner'] is List) {
        for (final p in data['res.partner'] as List) {
          if (p is Map && p['id'] is int) {
            partners[p['id'] as int] = p.cast<String, dynamic>();
          }
        }
      }
      final attachments = <int, Map<String, dynamic>>{};
      if (data['ir.attachment'] is List) {
        for (final a in data['ir.attachment'] as List) {
          if (a is Map && a['id'] is int) {
            attachments[a['id'] as int] = a.cast<String, dynamic>();
          }
        }
      }

      final rawList = data['mail.message'] ?? result['messages'];
      if (rawList is List) {
        for (final item in rawList) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item.cast<String, dynamic>());
            if (map['author'] is int && partners.containsKey(map['author'])) {
              map['author'] = partners[map['author']];
            }
            if (map['attachments'] is List) {
              map['attachments'] = (map['attachments'] as List)
                  .map((a) => a is int ? (attachments[a] ?? {'id': a}) : a)
                  .toList();
            }
            map['channel_id'] ??= channelId;
            parsed.add(ChatMessageModel.fromJson(map));
          }
        }
      }
    } else if (result is List) {
      for (final item in result) {
        if (item is Map) {
          parsed.add(
            ChatMessageModel.fromJson({
              ...item.cast<String, dynamic>(),
              'channel_id': channelId,
            }),
          );
        }
      }
    }

    // Return chronologically ascending (oldest -> newest)
    parsed.sort((a, b) => a.id.compareTo(b.id));
    return ApiResponse.success(parsed, statusCode: res.statusCode);
  }

  /// Edit or delete a `mail.message` according to Odoo permissions.
  /// Passing empty [newBody] clears content (Odoo's native soft-delete mechanism).
  Future<ApiResponse<void>> updateMessageContent({
    required int messageId,
    required String newBody,
  }) async {
    final htmlBody = newBody.trim().isEmpty
        ? ''
        : '<p>${HtmlUtils.escapeHtml(newBody.trim())}</p>';
    final res = await _jsonRpc(
      ApiConstants.mailMessageUpdateContent,
      {
        'message_id': messageId,
        'body': htmlBody,
        'attachment_ids': const <int>[],
      },
      fallbackError: newBody.isEmpty
          ? 'You do not have permission to delete this message.'
          : 'You do not have permission to edit this message.',
    );
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Message update rejected by Odoo');
  }

  /// Pin or unpin a message in a Discuss channel (Odoo 18 standard).
  Future<ApiResponse<void>> setMessagePin({
    required int channelId,
    required int messageId,
    required bool pinned,
  }) async {
    final res = await _jsonRpc(
      ApiConstants.discussSetMessagePin,
      {
        'channel_id': channelId,
        'message_id': messageId,
        'pinned': pinned,
      },
      fallbackError: 'Unable to update pin status',
    );
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Unable to update pin status');
  }

  /// Toggle star/bookmark on a message (`mail.message.toggle_message_starred`).
  Future<ApiResponse<void>> toggleMessageStar({required int messageId}) async {
    final res = await _jsonRpc(
      ApiConstants.mailMessageToggleStar,
      {
        'model': 'mail.message',
        'method': 'toggle_message_starred',
        'args': [
          [messageId],
        ],
        'kwargs': const <String, dynamic>{},
      },
      fallbackError: 'Unable to toggle star',
    );
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Unable to toggle star');
  }

  /// Mute or unmute a channel (`minutes = -1` for forever, `0` to unmute).
  Future<ApiResponse<void>> muteChannel({
    required int channelId,
    required int minutes,
  }) async {
    final res = await _jsonRpc(
      ApiConstants.discussChannelMute,
      {'channel_id': channelId, 'minutes': minutes},
      fallbackError: 'Unable to update mute setting',
    );
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Unable to update mute setting');
  }

  /// Add members to an existing group channel (Odoo 18 `discuss.channel.add_members`).
  Future<ApiResponse<void>> addGroupMembers({
    required int channelId,
    required List<int> partnerIds,
  }) async {
    final res = await _jsonRpc(
      ApiConstants.discussAddMembers,
      {
        'model': 'discuss.channel',
        'method': 'add_members',
        'args': [
          [channelId],
          partnerIds,
        ],
        'kwargs': const <String, dynamic>{},
      },
      fallbackError: 'Unable to add members to group',
    );
    return res.success
        ? ApiResponse.success(null, statusCode: res.statusCode)
        : ApiResponse.error(res.message ?? 'Unable to add members to group');
  }
}
