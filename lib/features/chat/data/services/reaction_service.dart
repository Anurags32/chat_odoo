import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/api_error_handler.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/dio_client.dart';
import '../../domain/models/channel_model.dart';

/// Supported reaction actions for `POST /api/chat/message/reaction`.
enum ReactionAction {
  add('add'),
  remove('remove');

  final String wireValue;
  const ReactionAction(this.wireValue);
}

/// Parsed response from `POST /api/chat/message/reaction`.
class ReactionApiResult {
  final int messageId;
  final String content;
  final ReactionAction action;
  final Map<String, MessageReactionDetail>? serverReactions;
  final String? message;

  const ReactionApiResult({
    required this.messageId,
    required this.content,
    required this.action,
    this.serverReactions,
    this.message,
  });

  /// True when the backend returned an authoritative reaction snapshot.
  bool get hasServerReactions => serverReactions != null;
}

/// Service integrating the exact Odoo reaction endpoint:
///   `POST {BASE_URL}/api/chat/message/reaction`
///   Body: `{ "message_id": <int>, "content": <emoji>, "action": "add" | "remove" }`
class ReactionService {
  final DioClient _dioClient;

  ReactionService({DioClient? dioClient})
    : _dioClient = dioClient ?? DioClient.instance;

  Future<ApiResponse<ReactionApiResult>> sendReaction({
    required int messageId,
    required String content,
    required ReactionAction action,
  }) async {
    final trimmedEmoji = content.trim();
    if (messageId <= 0) {
      return ApiResponse.error(
        'Cannot react to an unsent or invalid message.',
        statusCode: 400,
      );
    }
    if (trimmedEmoji.isEmpty) {
      return ApiResponse.error('Reaction emoji cannot be empty.', statusCode: 400);
    }

    try {
      final response = await _dioClient.post(
        ApiConstants.messageReaction,
        data: {
          'message_id': messageId,
          'content': trimmedEmoji,
          'action': action.wireValue,
        },
      );

      final statusCode = response.statusCode ?? 0;
      final body = response.data;

      if (statusCode >= 200 && statusCode < 300) {
        if (body is Map) {
          final statusField = body['status']?.toString().toLowerCase();
          final successField = body['success'];
          if (statusField == 'error' ||
              successField == false ||
              body['error'] != null) {
            return ApiResponse.error(
              ApiErrorHandler.extractBodyMessage(body) ??
                  'Unable to update reaction.',
              statusCode: statusCode,
            );
          }

          final parsedReactions = parseReactionsFromResponse(body);
          return ApiResponse.success(
            ReactionApiResult(
              messageId: messageId,
              content: trimmedEmoji,
              action: action,
              serverReactions: parsedReactions,
              message: body['message'] is String ? body['message'] as String : null,
            ),
            message: body['message'] is String ? body['message'] as String : null,
            statusCode: statusCode,
          );
        }

        return ApiResponse.success(
          ReactionApiResult(
            messageId: messageId,
            content: trimmedEmoji,
            action: action,
          ),
          statusCode: statusCode,
        );
      }

      return ApiResponse.error(
        ApiErrorHandler.extractBodyMessage(body) ??
            'Failed to update reaction (HTTP $statusCode).',
        statusCode: statusCode,
      );
    } on DioException catch (e) {
      return ApiResponse.error(
        ApiErrorHandler.extractDioMessage(
          e,
          fallback: 'Failed to update reaction. Please try again.',
        ),
        statusCode: e.response?.statusCode,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ReactionService] Unexpected error: $e');
      }
      return ApiResponse.error('Unexpected error while updating reaction.');
    }
  }

  /// Safely parse reactions returned by any supported backend response shape:
  /// - `{ "reactions": [ { "content": "👍", "count": 2, "partner_ids": [1, 2], "partner_names": [...] } ] }`
  /// - `{ "reactions": [ { "content": "👍", "partner_id": 7, "partner_name": "Alice" } ] }`
  /// - `{ "reactions": { "👍": 2, "❤️": 1 } }`
  /// - Nested inside `data`, `result`, or `message` maps.
  ///
  /// Returns `null` when the backend response does not include a reactions field
  /// (distinct from an explicit empty list `[]`, which returns `{}`).
  static Map<String, MessageReactionDetail>? parseReactionsFromResponse(
    Map<dynamic, dynamic> body,
  ) {
    dynamic raw;
    bool foundField = false;

    void inspectMap(Map<dynamic, dynamic> map) {
      if (foundField) return;
      if (map.containsKey('reactions')) {
        raw = map['reactions'];
        foundField = true;
        return;
      }
      if (map.containsKey('reaction_details')) {
        raw = map['reaction_details'];
        foundField = true;
        return;
      }
      for (final nestedKey in const ['data', 'result', 'message']) {
        final nested = map[nestedKey];
        if (nested is Map) {
          inspectMap(nested);
          if (foundField) return;
        }
      }
    }

    inspectMap(body);
    if (!foundField || raw == null) return null;

    final result = <String, MessageReactionDetail>{};

    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final emoji =
            (item['content'] ?? item['emoji'] ?? '').toString().trim();
        if (emoji.isEmpty) continue;

        final partnerIds = <int>[];
        final partnerNames = <String>[];

        // Case A: aggregated personas / partner_ids list
        final personas = item['personas'] ?? item['users'] ?? item['partners'];
        if (personas is List) {
          for (final p in personas) {
            if (p is Map) {
              final pid = _toInt(p['partner_id'] ?? p['id']);
              if (pid > 0 && !partnerIds.contains(pid)) partnerIds.add(pid);
              final name = p['name']?.toString().trim() ?? '';
              if (name.isNotEmpty && !partnerNames.contains(name)) {
                partnerNames.add(name);
              }
            } else {
              final pid = _toInt(p);
              if (pid > 0 && !partnerIds.contains(pid)) partnerIds.add(pid);
            }
          }
        }

        if (item['partner_ids'] is List) {
          for (final p in item['partner_ids'] as List) {
            final pid = _toInt(p);
            if (pid > 0 && !partnerIds.contains(pid)) partnerIds.add(pid);
          }
        }
        if (item['partner_names'] is List) {
          for (final n in item['partner_names'] as List) {
            final name = n?.toString().trim() ?? '';
            if (name.isNotEmpty && !partnerNames.contains(name)) {
              partnerNames.add(name);
            }
          }
        }

        // Case B: per-user reaction row { content, partner_id, partner_name }
        final singlePartnerId = _toInt(item['partner_id']);
        if (singlePartnerId > 0 && !partnerIds.contains(singlePartnerId)) {
          partnerIds.add(singlePartnerId);
        }
        final singleName = (item['partner_name'] ?? item['user_name'])
            ?.toString()
            .trim();
        if (singleName != null &&
            singleName.isNotEmpty &&
            !partnerNames.contains(singleName)) {
          partnerNames.add(singleName);
        }

        final existing = result[emoji];
        if (existing != null) {
          final mergedIds = List<int>.from(existing.partnerIds);
          for (final pid in partnerIds) {
            if (!mergedIds.contains(pid)) mergedIds.add(pid);
          }
          final mergedNames = List<String>.from(existing.partnerNames);
          for (final name in partnerNames) {
            if (!mergedNames.contains(name)) mergedNames.add(name);
          }
          final explicitCount = _toInt(item['count']);
          final mergedCount = explicitCount > 0
              ? explicitCount
              : (mergedIds.isNotEmpty ? mergedIds.length : existing.count + 1);
          result[emoji] = MessageReactionDetail(
            emoji: emoji,
            count: mergedCount,
            partnerIds: mergedIds,
            partnerNames: mergedNames,
          );
        } else {
          final explicitCount = _toInt(item['count']);
          final count = explicitCount > 0
              ? explicitCount
              : (partnerIds.isNotEmpty ? partnerIds.length : 1);
          if (count > 0) {
            result[emoji] = MessageReactionDetail(
              emoji: emoji,
              count: count,
              partnerIds: partnerIds,
              partnerNames: partnerNames,
            );
          }
        }
      }
      return result;
    }

    if (raw is Map) {
      raw.forEach((key, val) {
        final emoji = key.toString().trim();
        if (emoji.isEmpty) return;
        if (val is int && val > 0) {
          result[emoji] = MessageReactionDetail(emoji: emoji, count: val);
        } else if (val is Map) {
          final detail = MessageReactionDetail.fromJson({
            'emoji': emoji,
            ...val.cast<String, dynamic>(),
          });
          if (detail.count > 0) {
            result[emoji] = detail;
          }
        }
      });
      return result;
    }

    return null;
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value == null || value == false) return 0;
    return int.tryParse(value.toString()) ?? 0;
  }
}
