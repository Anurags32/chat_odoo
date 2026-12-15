import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/core/network/api_constants.dart';
import 'package:nspl_odoo/core/services/notification_service.dart';
import 'package:nspl_odoo/core/storage/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Notification Grouping, Suppression & Quick Reply Tests', () {
    test('channelNotificationId produces stable deterministic IDs per channel', () {
      final idA1 = NotificationService.channelNotificationId(16);
      final idA2 = NotificationService.channelNotificationId(16);
      final idB = NotificationService.channelNotificationId(17);

      expect(idA1, idA2);
      expect(idA1, isNot(idB));
      expect(idA1, greaterThanOrEqualTo(100000));
    });

    test('setActiveChannelId tracks active chat for foreground suppression', () {
      NotificationService.instance.setActiveChannelId(42);
      expect(NotificationService.instance.activeChannelId, 42);
      NotificationService.instance.setActiveChannelId(null);
      expect(NotificationService.instance.activeChannelId, isNull);
    });

    test('isGroupPayload handles empty/false group_name without misrouting DM replies', () {
      expect(
        NotificationService.isGroupPayload({
          'channel_id': '4',
          'is_group': 'false',
          'group_name': '',
        }),
        isFalse,
      );
      expect(
        NotificationService.isGroupPayload({
          'channel_id': '4',
          'group_name': 'false',
        }),
        isFalse,
      );
      expect(
        NotificationService.isGroupPayload({
          'channel_id': '9',
          'is_group': 'true',
          'group_name': 'Engineering',
        }),
        isTrue,
      );
      expect(
        NotificationService.isGroupPayload({
          'channel_id': '9',
          'group_name': 'Engineering',
        }),
        isTrue,
      );
    });

    test('sendDirectReply validates empty/invalid payloads safely', () async {
      expect(
        await NotificationService.sendDirectReply(
          payloadStr: null,
          replyText: 'hi',
          notificationId: 1,
        ),
        DirectReplyResult.invalidPayload,
      );
      expect(
        await NotificationService.sendDirectReply(
          payloadStr: jsonEncode({'channel_id': 16}),
          replyText: '   ',
          notificationId: 1,
        ),
        DirectReplyResult.invalidPayload,
      );
      expect(
        await NotificationService.sendDirectReply(
          payloadStr: jsonEncode({'title': 'No channel'}),
          replyText: 'Hello',
          notificationId: 1,
        ),
        DirectReplyResult.invalidPayload,
      );
    });

    test(
      'sendDirectReply handles HTTP 401 session expiry, HTTP 200 success, and duplicate suppression against local HTTP server',
      () async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousOverrides);

        SharedPreferences.setMockInitialValues({});
          await StorageService.init();

          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));

          final receivedHeaders = <HttpHeaders>[];
          int statusToReturn = 401;
          server.listen((HttpRequest req) async {
            receivedHeaders.add(req.headers);
            if (req.uri.path == '/api/chat/send') {
              req.response.statusCode = statusToReturn;
              req.response.headers.contentType = ContentType.json;
              req.response.write(
                statusToReturn == 200
                    ? jsonEncode({'success': true, 'message_id': 9001})
                    : jsonEncode({'error': 'Session expired'}),
              );
            } else {
              req.response.statusCode = 404;
            }
            await req.response.close();
          });

          ApiConstants.updateConfig(
            serverUrl: 'http://127.0.0.1:${server.port}',
            database: 'test18',
          );
          await StorageService.instance.saveServerConfig(
            serverUrl: 'http://127.0.0.1:${server.port}',
            database: 'test18',
          );
          await StorageService.instance.saveToken('expired_test_token');

          final payload = jsonEncode({
            'channel_id': 91,
            'sender_name': 'Anita',
          });

          // 1. HTTP 401 -> returns sessionExpired and includes required headers
          final res1 = await NotificationService.sendDirectReply(
            payloadStr: payload,
            replyText: 'Quick reply 401 test',
            notificationId: 100091,
          );
          expect(receivedHeaders.length, 1);
          expect(
            receivedHeaders.first.value('authorization'),
            'Bearer expired_test_token',
          );
          expect(
            receivedHeaders.first.value('ngrok-skip-browser-warning'),
            'true',
          );
          expect(res1, DirectReplyResult.sessionExpired);

          // 2. Rapid identical reply within 10s must be suppressed as duplicate!
          final res2 = await NotificationService.sendDirectReply(
            payloadStr: payload,
            replyText: 'Quick reply 401 test',
            notificationId: 100091,
          );
          expect(res2, DirectReplyResult.duplicateIgnored);
          expect(receivedHeaders.length, 1);

          // 3. Distinct reply against HTTP 200 succeeds cleanly
          statusToReturn = 200;
          final res3 = await NotificationService.sendDirectReply(
            payloadStr: payload,
            replyText: 'Fresh quick reply 200 test',
            notificationId: 100091,
          );
          expect(receivedHeaders.length, 2);
          expect(res3, DirectReplyResult.sent);
      },
    );
  });
}
