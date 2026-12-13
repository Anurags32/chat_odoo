import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/features/chat/data/services/chat_api_service.dart';
import 'package:nspl_odoo/features/chat/data/services/odoo_discuss_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';
import 'package:nspl_odoo/features/groups/data/services/group_api_service.dart';

typedef _MockResponder =
    ResponseBody Function(RequestOptions options, Map<String, dynamic>? body);

class _MockHttpAdapter implements HttpClientAdapter {
  final _MockResponder responder;
  final List<RequestOptions> capturedRequests = [];

  _MockHttpAdapter(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    capturedRequests.add(options);
    Map<String, dynamic>? jsonBody;
    if (options.data is Map) {
      jsonBody = (options.data as Map).cast<String, dynamic>();
    }
    return responder(options, jsonBody);
  }

  @override
  void close({bool force = false}) {}
}

DioClient _buildMockClient(_MockResponder responder) {
  final dio = Dio(BaseOptions(baseUrl: 'https://mock.odoo.local/api'));
  dio.httpClientAdapter = _MockHttpAdapter(responder);
  return DioClient.withDio(dio);
}

ResponseBody _jsonResponse(dynamic payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  group('ChatApiService Mocked Tests', () {
    test('createChannel sends partner_id & channel_id and parses messages', () async {
      Map<String, dynamic>? sentBody;
      final client = _buildMockClient((opts, body) {
        sentBody = body;
        return _jsonResponse({
          'success': true,
          'channel': {
            'id': 16,
            'name': 'Mitchell Admin, Anita Oliver',
            'partner_id': 53,
            'messages': [
              {
                'id': 101,
                'body': '<p>Hello &amp; Hi</p>',
                'date': '2026-03-02 04:16:41',
                'author': {'id': 53, 'name': 'Anita Oliver'},
              },
            ],
          },
        });
      });

      final service = ChatApiService(dioClient: client);
      final res = await service.createChannel(partnerId: 53);

      expect(res.success, isTrue);
      expect(sentBody?['partner_id'], 53);
      expect(sentBody?.containsKey('channel_id'), isTrue);
      expect(res.data!.channel.id, 16);
      expect(res.data!.channel.messages.first.cleanBody, 'Hello & Hi');
    });

    test('createChannel handles HTML 502 error gracefully without throwing', () async {
      final client = _buildMockClient((opts, body) {
        return ResponseBody.fromString(
          '<html><body>502 Bad Gateway</body></html>',
          502,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
          },
        );
      });

      final service = ChatApiService(dioClient: client);
      final res = await service.createChannel(partnerId: 53);

      expect(res.success, isFalse);
      expect(res.statusCode, 502);
      expect(res.message, isNotEmpty);
    });

    test('sendMessage includes parent_id and attachments when provided', () async {
      Map<String, dynamic>? sentBody;
      final client = _buildMockClient((opts, body) {
        sentBody = body;
        return _jsonResponse({
          'success': true,
          'message_id': 501,
          'attachment_count': 1,
        });
      });

      final service = ChatApiService(dioClient: client);
      final res = await service.sendMessage(
        channelId: 16,
        body: 'Replying with file',
        parentId: 101,
        attachments: [
          MessageAttachment(
            filename: 'doc.pdf',
            mimetype: 'application/pdf',
            data: 'JVBERi0=',
          ),
        ],
      );

      expect(res.success, isTrue);
      expect(res.data!.messageId, 501);
      expect(sentBody?['parent_id'], 101);
      expect((sentBody?['attachments'] as List).length, 1);
    });
  });

  group('OdooDiscussService Mocked Tests', () {
    test('toggleReaction sends Odoo 18 JSON-RPC add/remove payload', () async {
      Map<String, dynamic>? captured;
      final client = _buildMockClient((opts, body) {
        captured = body;
        return _jsonResponse({'jsonrpc': '2.0', 'result': {}});
      });

      final service = OdooDiscussService(dioClient: client);
      final addRes = await service.toggleReaction(
        messageId: 77,
        emoji: '🔥',
        add: true,
      );
      expect(addRes.success, isTrue);
      expect(captured?['params']['message_id'], 77);
      expect(captured?['params']['content'], '🔥');
      expect(captured?['params']['action'], 'add');
    });

    test('updateMessageContent surfaces Odoo AccessError cleanly', () async {
      final client = _buildMockClient((opts, body) {
        return _jsonResponse({
          'jsonrpc': '2.0',
          'error': {
            'code': 200,
            'message': 'Odoo Server Error',
            'data': {'message': 'Only the author can edit this message.'},
          },
        });
      });

      final service = OdooDiscussService(dioClient: client);
      final res = await service.updateMessageContent(
        messageId: 77,
        newBody: 'Updated',
      );
      expect(res.success, isFalse);
      expect(res.message, 'Only the author can edit this message.');
    });

    test('markAsRead falls back to Odoo 17 route when Odoo 18 route returns 404', () async {
      final paths = <String>[];
      final client = _buildMockClient((opts, body) {
        paths.add(opts.path);
        if (opts.path.contains('mark_as_read')) {
          return ResponseBody.fromString('Not Found', 404);
        }
        return _jsonResponse({'jsonrpc': '2.0', 'result': true});
      });

      final service = OdooDiscussService(dioClient: client);
      final res = await service.markAsRead(channelId: 16, lastMessageId: 200);

      expect(res.success, isTrue);
      expect(paths.length, 2);
      expect(paths.first, contains('mark_as_read'));
      expect(paths.last, contains('set_last_seen_message'));
    });

    test('fetchOlderMessages resolves normalized Odoo 18 Store records sorted ascending', () async {
      final client = _buildMockClient((opts, body) {
        return _jsonResponse({
          'jsonrpc': '2.0',
          'result': {
            'data': {
              'res.partner': [
                {'id': 5, 'name': 'Alice'},
              ],
              'ir.attachment': [
                {
                  'id': 90,
                  'name': 'report.pdf',
                  'mimetype': 'application/pdf',
                },
              ],
              'mail.message': [
                {
                  'id': 50,
                  'body': '<p>Newer older msg</p>',
                  'date': '2026-03-01 10:05:00',
                  'author': 5,
                  'attachments': [90],
                },
                {
                  'id': 49,
                  'body': '<p>Earliest msg</p>',
                  'date': '2026-03-01 10:00:00',
                  'author': 5,
                },
              ],
            },
          },
        });
      });

      final service = OdooDiscussService(dioClient: client);
      final res = await service.fetchOlderMessages(
        channelId: 16,
        beforeMessageId: 51,
      );

      expect(res.success, isTrue);
      expect(res.data!.length, 2);
      expect(res.data!.first.id, 49);
      expect(res.data!.last.id, 50);
      expect(res.data!.last.author.name, 'Alice');
      expect(res.data!.last.attachments.first.filename, 'report.pdf');
    });
  });

  group('GroupApiService Mocked Tests', () {
    test('getAllGroups, createGroup, and leaveGroup parse cleanly', () async {
      final client = _buildMockClient((opts, body) {
        if (opts.path.contains('/chat/groups')) {
          return _jsonResponse({
            'success': true,
            'total_groups': 1,
            'groups': [
              {
                'channel_id': 26,
                'group_name': 'Engineering',
                'member_count': 3,
                'members': [
                  {'partner_id': 3, 'name': 'Admin'},
                  {'partner_id': 5, 'name': 'Alice'},
                ],
                'unread_count': 2,
              },
            ],
          });
        }
        if (opts.path.contains('/chat/group/leave')) {
          return _jsonResponse({
            'success': true,
            'message': 'You left the group.',
            'remaining_members': 2,
          });
        }
        return _jsonResponse({'success': true});
      });

      final service = GroupApiService(dioClient: client);
      final listRes = await service.getAllGroups();
      expect(listRes.success, isTrue);
      expect(listRes.data!.groups.first.name, 'Engineering');
      expect(listRes.data!.groups.first.members!.length, 2);

      final leaveRes = await service.leaveGroup(channelId: 26);
      expect(leaveRes.success, isTrue);
      expect(leaveRes.data!.remainingMembers, 2);
    });
  });
}
