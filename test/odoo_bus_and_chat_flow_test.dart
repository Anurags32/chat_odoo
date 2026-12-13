import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/core/network/odoo_bus_service.dart';
import 'package:nspl_odoo/features/chat/data/providers/chat_api_provider.dart';
import 'package:nspl_odoo/features/chat/data/repositories/reaction_repository.dart';
import 'package:nspl_odoo/features/chat/data/services/chat_api_service.dart';
import 'package:nspl_odoo/features/chat/data/services/odoo_discuss_service.dart';
import 'package:nspl_odoo/features/chat/data/services/reaction_service.dart';

class _StubAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions opts) handler;
  _StubAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}

DioClient _mockClient(ResponseBody Function(RequestOptions opts) handler) {
  final dio = Dio(BaseOptions(baseUrl: 'https://mock.odoo.local/api'));
  dio.httpClientAdapter = _StubAdapter(handler);
  return DioClient.withDio(dio);
}

ResponseBody _okJson(dynamic data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  setUp(() {
    OdooBusService.instance.skipSocketConnect = true;
  });

  tearDown(() {
    OdooBusService.instance.skipSocketConnect = false;
  });

  group('OdooBusService Frame Parsing Tests', () {
    test('parses Odoo 18 discuss.channel/new_message with Store lookup', () async {
      final futureEvent = OdooBusService.instance.incomingMessages.first;

      OdooBusService.instance.processRawFrames([
        {
          'id': 4001,
          'message': {
            'type': 'discuss.channel/new_message',
            'payload': {
              'id': 42,
              'data': {
                'res.partner': [
                  {'id': 12, 'name': 'Anita Oliver'},
                ],
                'ir.attachment': [
                  {
                    'id': 701,
                    'name': 'invoice.pdf',
                    'mimetype': 'application/pdf',
                  },
                ],
                'mail.message': [
                  {
                    'id': 888,
                    'body': '<p>Please review &amp; approve</p>',
                    'date': '2026-03-03 11:00:00',
                    'author': 12,
                    'attachments': [701],
                  },
                ],
              },
            },
          },
        },
      ]);

      final ev = await futureEvent;
      expect(ev.channelId, 42);
      expect(ev.message.id, 888);
      expect(ev.message.cleanBody, 'Please review & approve');
      expect(ev.message.author.name, 'Anita Oliver');
      expect(ev.message.attachments.first.filename, 'invoice.pdf');
    });

    test('parses typing, presence, and read receipts from Bus frames', () async {
      final typingFuture = OdooBusService.instance.typingEvents.first;
      final presenceFuture = OdooBusService.instance.presenceEvents.first;
      final receiptFuture = OdooBusService.instance.readReceiptEvents.first;

      OdooBusService.instance.processRawFrames([
        {
          'id': 4002,
          'message': {
            'type': 'discuss.channel.member/typing_status',
            'payload': {
              'channel_id': 42,
              'partner_id': 12,
              'partner_name': 'Anita Oliver',
              'is_typing': true,
            },
          },
        },
        {
          'id': 4003,
          'message': {
            'type': 'bus.bus/im_status_updated',
            'payload': {'partner_id': 12, 'im_status': 'online'},
          },
        },
        {
          'id': 4004,
          'message': {
            'type': 'discuss.channel.member/seen',
            'payload': {
              'channel_id': 42,
              'partner_id': 12,
              'last_message_id': 888,
            },
          },
        },
      ]);

      final typing = await typingFuture;
      final presence = await presenceFuture;
      final receipt = await receiptFuture;

      expect(typing.channelId, 42);
      expect(typing.isTyping, isTrue);
      expect(presence.partnerId, 12);
      expect(presence.imStatus, 'online');
      expect(receipt.seenMessageId, 888);
    });
  });

  group('ChatNotifier Real-Time Isolation, Deduplication, Reactions & Receipts', () {
    test('ignores Bus messages from other channels (prevents cross-channel leak)', () async {
      final client = _mockClient((opts) {
        return _okJson({
          'success': true,
          'channel': {
            'id': 10,
            'name': 'Channel A',
            'partner_id': 20,
            'messages': [],
          },
        });
      });

      final notifier = ChatNotifier(
        ChatApiService(dioClient: client),
        discussService: OdooDiscussService(dioClient: client),
      );
      addTearDown(notifier.dispose);

      await notifier.createChannel(20);
      expect(notifier.state.channel!.id, 10);

      // Emit a message for Channel 99 (different channel)
      OdooBusService.instance.processRawFrames([
        {
          'id': 5001,
          'message': {
            'type': 'discuss.channel/new_message',
            'payload': {
              'id': 99,
              'data': {
                'mail.message': [
                  {
                    'id': 9991,
                    'body': '<p>Wrong channel</p>',
                    'date': '2026-03-03 12:00:00',
                    'author': {'id': 77, 'name': 'Other'},
                  },
                ],
              },
            },
          },
        },
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.messages, isEmpty);

      // Emit a message for Channel 10 (active channel)
      OdooBusService.instance.processRawFrames([
        {
          'id': 5002,
          'message': {
            'type': 'discuss.channel/new_message',
            'payload': {
              'id': 10,
              'data': {
                'mail.message': [
                  {
                    'id': 9992,
                    'body': '<p>Right channel</p>',
                    'date': '2026-03-03 12:00:05',
                    'author': {'id': 20, 'name': 'Partner'},
                  },
                ],
              },
            },
          },
        },
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.messages.length, 1);
      expect(notifier.state.messages.first.cleanBody, 'Right channel');
    });

    test('toggleReaction adds then removes reaction via /api/chat/message/reaction and rolls back on failure', () async {
      bool shouldFail = false;
      final reactionCalls = <Map<String, dynamic>>[];
      final client = _mockClient((opts) {
        if (opts.path.contains('/chat/channel')) {
          return _okJson({
            'success': true,
            'channel': {
              'id': 10,
              'name': 'Test',
              'partner_id': 20,
              'messages': [
                {
                  'id': 300,
                  'body': '<p>Hi</p>',
                  'date': '2026-03-03 12:00:00',
                  'author': {'id': 20, 'name': 'Partner'},
                },
              ],
            },
          });
        }
        if (opts.path.contains('/chat/message/reaction')) {
          reactionCalls.add(Map<String, dynamic>.from(opts.data as Map));
          if (shouldFail) {
            return _okJson({
              'status': 'error',
              'message': 'Permission denied',
            });
          }
          return _okJson({'status': 'success'});
        }
        return _okJson({'jsonrpc': '2.0', 'result': {}});
      });

      final notifier = ChatNotifier(
        ChatApiService(dioClient: client),
        discussService: OdooDiscussService(dioClient: client),
        reactionRepository: ReactionRepository(
          service: ReactionService(dioClient: client),
        ),
      );
      addTearDown(notifier.dispose);
      await notifier.createChannel(20);

      // Add reaction
      final added = await notifier.toggleReaction(300, '👍');
      expect(added, isTrue);
      expect(notifier.state.messages.first.effectiveReactions['👍'], 1);
      expect(reactionCalls.last, {
        'message_id': 300,
        'content': '👍',
        'action': 'add',
      });

      // Toggle same emoji again -> removes reaction
      final removed = await notifier.toggleReaction(300, '👍');
      expect(removed, isTrue);
      expect(notifier.state.messages.first.effectiveReactions['👍'], isNull);
      expect(reactionCalls.last, {
        'message_id': 300,
        'content': '👍',
        'action': 'remove',
      });

      // Backend error -> rolls back cleanly
      shouldFail = true;
      final failed = await notifier.toggleReaction(300, '❤️');
      expect(failed, isFalse);
      expect(notifier.state.messages.first.effectiveReactions['❤️'], isNull);
      expect(notifier.state.error, isNotNull);
    });

    test('failed send keeps message in failed state and retry succeeds without duplicate', () async {
      int sendAttempts = 0;
      final client = _mockClient((opts) {
        if (opts.path.contains('/chat/channel')) {
          return _okJson({
            'success': true,
            'channel': {
              'id': 15,
              'name': 'Test',
              'partner_id': 25,
              'messages': [],
            },
          });
        }
        if (opts.path.contains('/chat/send')) {
          sendAttempts++;
          if (sendAttempts == 1) {
            return ResponseBody.fromString('Service Unavailable', 503);
          }
          return _okJson({
            'success': true,
            'message_id': 777,
            'attachment_count': 0,
          });
        }
        return _okJson({'jsonrpc': '2.0', 'result': {}});
      });

      final notifier = ChatNotifier(
        ChatApiService(dioClient: client),
        discussService: OdooDiscussService(dioClient: client),
      );
      addTearDown(notifier.dispose);
      await notifier.createChannel(25);

      final firstAttempt = await notifier.sendMessage('Offline hello');
      expect(firstAttempt, isFalse);
      expect(notifier.state.messages.length, 1);
      expect(notifier.state.messages.first.isFailed, isTrue);

      final failedTempId = notifier.state.messages.first.id;
      final retryOk = await notifier.retryFailedMessage(failedTempId);
      expect(retryOk, isTrue);
      expect(notifier.state.messages.length, 1);
      expect(notifier.state.messages.first.id, 777);
      expect(notifier.state.messages.first.deliveryStatus, 'sent');

      // Read receipt transition: sent -> delivered -> read
      notifier.applyReadReceipt(fetchedMessageId: 777);
      expect(notifier.state.messages.first.deliveryStatus, 'delivered');
      notifier.applyReadReceipt(seenMessageId: 777);
      expect(notifier.state.messages.first.deliveryStatus, 'read');
    });
  });
}
