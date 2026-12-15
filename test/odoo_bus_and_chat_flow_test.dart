import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/core/network/odoo_bus_service.dart';
import 'package:nspl_odoo/features/chat/data/providers/chat_api_provider.dart';
import 'package:nspl_odoo/features/chat/data/repositories/reaction_repository.dart';
import 'package:nspl_odoo/features/chat/data/services/chat_api_service.dart';
import 'package:nspl_odoo/features/chat/data/services/odoo_discuss_service.dart';
import 'package:nspl_odoo/features/chat/data/services/reaction_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';
import 'package:nspl_odoo/features/chat/presentation/widgets/message_bubble.dart';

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
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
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

    test('parses Odoo 18 Store normalized typing_status with isTyping true and false', () async {
      final events = <OdooTypingEvent>[];
      final sub = OdooBusService.instance.typingEvents.listen(events.add);
      addTearDown(sub.cancel);

      OdooBusService.instance.processRawFrames([
        {
          'id': 4010,
          'message': {
            'type': 'discuss.channel.member/typing_status',
            'payload': {
              'isTyping': true,
              'data': {
                'discuss.channel.member': [
                  {
                    'id': 99,
                    'persona': {'id': 3, 'type': 'partner'},
                    'thread': {'id': 4, 'model': 'discuss.channel'},
                  },
                ],
                'res.partner': [
                  {'id': 3, 'name': 'Administrator'},
                ],
              },
            },
          },
        },
        {
          'id': 4011,
          'message': {
            'type': 'discuss.channel.member/typing_status',
            'payload': {
              'isTyping': false,
              'thread': {'id': 4, 'model': 'discuss.channel'},
              'persona': {'id': 3, 'type': 'partner'},
            },
          },
        },
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events.length, 2);
      expect(events[0].channelId, 4);
      expect(events[0].partnerId, 3);
      expect(events[0].partnerName, 'Administrator');
      expect(events[0].isTyping, isTrue);
      expect(events[1].channelId, 4);
      expect(events[1].partnerId, 3);
      expect(events[1].isTyping, isFalse);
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

    test(
      'notification quick-reply Bus echo aligns RIGHT (isMe=true) even when myPartnerId is missing and enriches Odoo 18 Map author',
      () async {
        final client = _mockClient((opts) {
          if (opts.path.contains('/chat/channel')) {
            return _okJson({
              'success': true,
              'channel': {
                'id': 4,
                'name': 'Administrator',
                'partner_id': 3,
                'messages': [],
              },
            });
          }
          return _okJson({'jsonrpc': '2.0', 'result': {}});
        });

        final notifier = ChatNotifier(
          ChatApiService(dioClient: client),
          discussService: OdooDiscussService(dioClient: client),
        );
        addTearDown(notifier.dispose);
        await notifier.createChannel(3);

        // Simulate Frame 1: partial `mail.record/insert` without author
        // followed immediately by Frame 2: `discuss.channel/new_message`
        // with Odoo 18 Map author `{"id": 7, "type": "partner"}` + `res.partner`.
        OdooBusService.instance.processRawFrames([
          {
            'id': 6001,
            'message': {
              'type': 'mail.record/insert',
              'payload': {
                'mail.message': [
                  {
                    'id': 1200,
                    'res_id': 4,
                    'body': '<p>Reply from notification</p>',
                    'date': '2026-12-13 16:30:00',
                  },
                ],
              },
            },
          },
          {
            'id': 6002,
            'message': {
              'type': 'discuss.channel/new_message',
              'payload': {
                'id': 4,
                'data': {
                  'res.partner': [
                    {'id': 7, 'name': 'bunny'},
                  ],
                  'mail.message': [
                    {
                      'id': 1200,
                      'res_id': 4,
                      'body': '<p>Reply from notification</p>',
                      'date': '2026-12-13 16:30:00',
                      'author': {'id': 7, 'type': 'partner'},
                    },
                  ],
                },
              },
            },
          },
        ]);

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(notifier.state.messages.length, 1);
        final msg = notifier.state.messages.first;
        expect(msg.id, 1200);
        expect(msg.author.id, 7);
        expect(msg.author.name, 'bunny');
        expect(msg.isMe, isTrue);

        // Incoming message from partner 3 must still align LEFT (isMe=false)
        OdooBusService.instance.processRawFrames([
          {
            'id': 6003,
            'message': {
              'type': 'discuss.channel/new_message',
              'payload': {
                'id': 4,
                'data': {
                  'res.partner': [
                    {'id': 3, 'name': 'Administrator'},
                  ],
                  'mail.message': [
                    {
                      'id': 1201,
                      'res_id': 4,
                      'body': '<p>Other person message</p>',
                      'date': '2026-12-13 16:30:05',
                      'author': {'id': 3, 'type': 'partner'},
                    },
                  ],
                },
              },
            },
          },
        ]);

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(notifier.state.messages.length, 2);
        final incoming = notifier.state.messages.last;
        expect(incoming.id, 1201);
        expect(incoming.author.name, 'Administrator');
        expect(incoming.isMe, isFalse);
      },
    );
  });

  group('Reply Quote Parsing, Hydration & Bubble Rendering Tests', () {
    test(
      'Odoo 18 discuss.channel/new_message resolves integer parentMessage from Store and skips duplicate parent emission',
      () async {
        final received = <OdooBusMessageEvent>[];
        final sub = OdooBusService.instance.incomingMessages.listen(
          received.add,
        );
        addTearDown(sub.cancel);

        OdooBusService.instance.processRawFrames([
          {
            'id': 7001,
            'message': {
              'type': 'discuss.channel/new_message',
              'payload': {
                'id': 4,
                'data': {
                  'res.partner': [
                    {'id': 7, 'name': 'bunny'},
                    {'id': 3, 'name': 'Administrator'},
                  ],
                  'mail.message': [
                    {
                      'id': 23,
                      'res_id': 4,
                      'body': '<p>Bol kaha hai</p>',
                      'date': '2026-12-15 10:00:00',
                      'author': {'id': 7, 'type': 'partner'},
                    },
                    {
                      'id': 25,
                      'res_id': 4,
                      'body': '<p>Reply de raha hu</p>',
                      'date': '2026-12-15 10:01:00',
                      'author': {'id': 3, 'type': 'partner'},
                      'parentMessage': 23,
                    },
                  ],
                },
              },
            },
          },
        ]);

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(received.length, 1);
        final replyEvent = received.single;
        expect(replyEvent.channelId, 4);
        expect(replyEvent.message.id, 25);
        expect(replyEvent.message.cleanBody, 'Reply de raha hu');
        expect(replyEvent.message.replyToId, 23);
        expect(replyEvent.message.replyToText, 'Bol kaha hai');
        expect(replyEvent.message.replyToAuthor, 'bunny');
      },
    );

    test(
      'Odoo 18 reply to media-only parent (voice note / photo) builds clean fallback preview text',
      () async {
        final received = <OdooBusMessageEvent>[];
        final sub = OdooBusService.instance.incomingMessages.listen(
          received.add,
        );
        addTearDown(sub.cancel);

        OdooBusService.instance.processRawFrames([
          {
            'id': 7002,
            'message': {
              'type': 'discuss.channel/new_message',
              'payload': {
                'id': 4,
                'data': {
                  'res.partner': [
                    {'id': 12, 'name': 'Anita Oliver'},
                    {'id': 7, 'name': 'bunny'},
                  ],
                  'ir.attachment': [
                    {
                      'id': 910,
                      'name': 'voice_123.mp3',
                      'mimetype': 'audio/mpeg',
                    },
                  ],
                  'mail.message': [
                    {
                      'id': 30,
                      'res_id': 4,
                      'body': '',
                      'date': '2026-12-15 10:05:00',
                      'author': 12,
                      'attachments': [910],
                    },
                    {
                      'id': 31,
                      'res_id': 4,
                      'body': '<p>Got your audio!</p>',
                      'date': '2026-12-15 10:05:30',
                      'author': 7,
                      'parentMessage': 30,
                    },
                  ],
                },
              },
            },
          },
        ]);

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(received.length, 1);
        expect(received.single.message.id, 31);
        expect(received.single.message.replyToId, 30);
        expect(received.single.message.replyToAuthor, 'Anita Oliver');
        expect(received.single.message.replyToText, '🎤 Voice message');

        // Also check photo description helper directly
        expect(
          ChatMessageModel.describeAttachmentPreview(
            MessageAttachment(
              id: 1,
              filename: 'pic.jpg',
              mimetype: 'image/jpeg',
            ),
          ),
          '📷 Photo',
        );
      },
    );

    test(
      'ChatNotifier.createChannel enriches missing reply quotes from Odoo 18 /discuss/channel/messages',
      () async {
        final client = _mockClient((opts) {
          if (opts.path.contains('/chat/channel')) {
            // Custom API omits parent_id / reply_to_text completely
            return _okJson({
              'success': true,
              'channel': {
                'id': 4,
                'name': 'Administrator',
                'partner_id': 3,
                'messages': [
                  {
                    'id': 23,
                    'body': '<p>Bol kaha hai</p>',
                    'date': '2026-12-15 10:00:00',
                    'author': {'id': 7, 'name': 'bunny'},
                  },
                  {
                    'id': 25,
                    'body': '<p>Reply de raha hu</p>',
                    'date': '2026-12-15 10:01:00',
                    'author': {'id': 3, 'name': 'Administrator'},
                  },
                ],
              },
            });
          }
          if (opts.path.contains('/discuss/channel/messages')) {
            // Native Odoo 18 Discuss Store returns parentMessage link
            return _okJson({
              'jsonrpc': '2.0',
              'result': {
                'data': {
                  'res.partner': [
                    {'id': 7, 'name': 'bunny'},
                    {'id': 3, 'name': 'Administrator'},
                  ],
                  'mail.message': [
                    {
                      'id': 23,
                      'body': '<p>Bol kaha hai</p>',
                      'date': '2026-12-15 10:00:00',
                      'author': {'id': 7, 'type': 'partner'},
                    },
                    {
                      'id': 25,
                      'body': '<p>Reply de raha hu</p>',
                      'date': '2026-12-15 10:01:00',
                      'author': {'id': 3, 'type': 'partner'},
                      'parentMessage': 23,
                    },
                  ],
                },
              },
            });
          }
          return _okJson({'jsonrpc': '2.0', 'result': {}});
        });

        final notifier = ChatNotifier(
          ChatApiService(dioClient: client),
          discussService: OdooDiscussService(dioClient: client),
        );
        addTearDown(notifier.dispose);

        await notifier.createChannel(3);
        // Let background Odoo Discuss reply-quote enrichment complete
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(notifier.state.messages.length, 2);
        final replyMsg = notifier.state.messages.firstWhere((m) => m.id == 25);
        expect(replyMsg.replyToId, 23);
        expect(replyMsg.replyToText, 'Bol kaha hai');
        expect(replyMsg.replyToAuthor, 'bunny');
      },
    );

    testWidgets(
      'MessageBubble displays reply quote with author/text and falls back cleanly when only replyToId exists',
      (tester) async {
        var tapped = false;
        final msgWithQuote = ChatMessageModel(
          id: 25,
          body: 'Reply de raha hu',
          date: '2026-12-15 10:01:00',
          author: MessageAuthor(id: 3, name: 'Administrator'),
          replyToId: 23,
          replyToAuthor: 'bunny',
          replyToText: 'Bol kaha hai',
        );

        final msgIdOnly = ChatMessageModel(
          id: 26,
          body: 'Replying to older message',
          date: '2026-12-15 10:02:00',
          author: MessageAuthor(id: 7, name: 'bunny'),
          replyToId: 10,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  MessageBubble(
                    message: msgWithQuote,
                    isMe: false,
                    onTapReplyQuote: () => tapped = true,
                  ),
                  MessageBubble(message: msgIdOnly, isMe: true),
                ],
              ),
            ),
          ),
        );

        expect(find.text('bunny'), findsOneWidget);
        expect(find.text('Bol kaha hai'), findsOneWidget);
        expect(find.text('Replied to a message'), findsOneWidget);

        await tester.tap(find.text('Bol kaha hai'));
        expect(tapped, isTrue);
      },
    );
  });
}
