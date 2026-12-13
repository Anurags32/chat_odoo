import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/core/network/api_constants.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/features/chat/data/repositories/reaction_repository.dart';
import 'package:nspl_odoo/features/chat/data/services/reaction_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';

class _ReactionMockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> captured = [];

  _ReactionMockAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    captured.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResp(
  Map<String, dynamic> body, {
  int status = 200,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

DioClient _buildClient(_ReactionMockAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
  dio.httpClientAdapter = adapter;
  return DioClient.withDio(dio);
}

void main() {
  group('ReactionService & ReactionRepository API Tests', () {
    test('add 👍 reaction calls POST /api/chat/message/reaction with exact body', () async {
      final adapter = _ReactionMockAdapter((options) async {
        return _jsonResp({
          'status': 'success',
          'reactions': [
            {
              'content': '👍',
              'count': 1,
              'partner_ids': [7],
              'partner_names': ['Alice'],
            },
          ],
        });
      });

      final service = ReactionService(dioClient: _buildClient(adapter));
      final repo = ReactionRepository(service: service);

      final res = await repo.addReaction(messageId: 125, emoji: '👍');

      expect(res.success, isTrue);
      expect(adapter.captured.length, 1);
      final req = adapter.captured.first;
      expect(req.method, 'POST');
      expect(req.uri.path, '/api/chat/message/reaction');
      expect(req.data, {
        'message_id': 125,
        'content': '👍',
        'action': 'add',
      });
      expect(res.data?.hasServerReactions, isTrue);
      expect(res.data?.serverReactions?['👍']?.count, 1);
      expect(res.data?.serverReactions?['👍']?.partnerIds, [7]);
    });

    test('add ❤️ and multiple reactions parse per-row and map formats cleanly', () async {
      final adapter = _ReactionMockAdapter((options) async {
        return _jsonResp({
          'status': 'success',
          'data': {
            'reactions': [
              {'content': '❤️', 'partner_id': 7, 'partner_name': 'Alice'},
              {'content': '❤️', 'partner_id': 9, 'partner_name': 'Bob'},
              {'content': '🎉', 'partner_id': 9, 'partner_name': 'Bob'},
            ],
          },
        });
      });

      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );
      final res = await repo.addReaction(messageId: 125, emoji: '❤️');

      expect(res.success, isTrue);
      expect(adapter.captured.first.data['content'], '❤️');
      expect(adapter.captured.first.data['action'], 'add');
      expect(res.data?.serverReactions?['❤️']?.count, 2);
      expect(res.data?.serverReactions?['❤️']?.partnerNames, ['Alice', 'Bob']);
      expect(res.data?.serverReactions?['🎉']?.count, 1);
    });

    test('remove reaction sends action="remove" and parses empty snapshot', () async {
      final adapter = _ReactionMockAdapter((options) async {
        return _jsonResp({'status': 'success', 'reactions': []});
      });

      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );
      final res = await repo.removeReaction(messageId: 125, emoji: '👍');

      expect(res.success, isTrue);
      expect(adapter.captured.first.data, {
        'message_id': 125,
        'content': '👍',
        'action': 'remove',
      });
      expect(res.data?.hasServerReactions, isTrue);
      expect(res.data?.serverReactions, isEmpty);
    });

    test('rejects invalid message ID without issuing network request', () async {
      final adapter = _ReactionMockAdapter((_) async => _jsonResp({}));
      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );

      final res = await repo.addReaction(messageId: 0, emoji: '👍');

      expect(res.success, isFalse);
      expect(res.statusCode, 400);
      expect(adapter.captured, isEmpty);
    });

    test('handles HTTP 401 unauthorized response cleanly', () async {
      final adapter = _ReactionMockAdapter((_) async {
        return _jsonResp(
          {
            'status': 'error',
            'message': 'Authorization token missing or invalid.',
          },
          status: 401,
        );
      });

      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );
      final res = await repo.addReaction(messageId: 125, emoji: '🔥');

      expect(res.success, isFalse);
      expect(res.statusCode, 401);
      expect(res.message, contains('Authorization token'));
    });

    test('handles HTTP 500 server error cleanly', () async {
      final adapter = _ReactionMockAdapter((_) async {
        return _jsonResp({'status': 'error', 'message': 'Internal Server Error'}, status: 500);
      });

      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );
      final res = await repo.addReaction(messageId: 125, emoji: '👏');

      expect(res.success, isFalse);
      expect(res.statusCode, 500);
    });

    test('handles network timeout gracefully', () async {
      final adapter = _ReactionMockAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionTimeout,
        );
      });

      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );
      final res = await repo.addReaction(messageId: 125, emoji: '😮');

      expect(res.success, isFalse);
      expect(res.message?.toLowerCase(), contains('timed out'));
    });

    test('prevents duplicate concurrent reaction requests for same message+emoji', () async {
      final completer = Completer<ResponseBody>();
      final adapter = _ReactionMockAdapter((_) => completer.future);
      final repo = ReactionRepository(
        service: ReactionService(dioClient: _buildClient(adapter)),
      );

      final firstFuture = repo.addReaction(messageId: 125, emoji: '👍');
      // Immediately fire a duplicate tap before first finishes
      final duplicateRes = await repo.addReaction(messageId: 125, emoji: '👍');

      expect(duplicateRes.success, isFalse);
      expect(duplicateRes.statusCode, 409);

      completer.complete(_jsonResp({'status': 'success'}));
      final firstRes = await firstFuture;
      expect(firstRes.success, isTrue);
      expect(adapter.captured.length, 1);
      expect(repo.isRequestInFlight(125, '👍'), isFalse);
    });

    test('applyOptimisticToggle adds then removes current user cleanly', () {
      final base = ChatMessageModel(
        id: 125,
        body: 'Hello',
        date: '2026-12-13 10:00:00',
        author: MessageAuthor(id: 2, name: 'Bob'),
      );

      final added = ReactionRepository.applyOptimisticToggle(
        message: base,
        emoji: '🎉',
        myPartnerId: 7,
        myName: 'Alice',
      );
      expect(added.isAdding, isTrue);
      expect(added.updatedMessage.effectiveReactions['🎉'], 1);
      expect(added.updatedMessage.reactionDetails['🎉']?.hasReacted(7), isTrue);

      final removed = ReactionRepository.applyOptimisticToggle(
        message: added.updatedMessage,
        emoji: '🎉',
        myPartnerId: 7,
        myName: 'Alice',
      );
      expect(removed.isAdding, isFalse);
      expect(removed.updatedMessage.effectiveReactions.containsKey('🎉'), isFalse);
    });
  });
}
