import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/core/config/app_environment.dart';
import 'package:nspl_odoo/core/network/attachment_url_builder.dart';
import 'package:nspl_odoo/core/storage/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/features/chat/data/services/attachment_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';

class _BinaryMockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> captured = [];

  _BinaryMockAdapter(this.handler);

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

void main() {
  group('AppEnvironmentConfig Tests', () {
    test('defaults to verified Odoo 18 backend URL and test18 database', () {
      final dev = AppEnvironmentConfig.forEnvironment(
        AppEnvironment.development,
        baseUrlOverride: '',
        dbOverride: '',
      );
      expect(dev.baseUrl, 'https://9374-117-222-140-113.ngrok-free.app');
      expect(dev.database, 'test18');
      expect(dev.enableDebugLogs, isTrue);

      final prod = AppEnvironmentConfig.forEnvironment(
        AppEnvironment.production,
        baseUrlOverride: 'https://chat.company.example',
        dbOverride: 'prod_db',
      );
      expect(prod.baseUrl, 'https://chat.company.example');
      expect(prod.database, 'prod_db');
      expect(prod.enableDebugLogs, isFalse);
    });

    test(
      'migrates retired cached ngrok default URL without touching custom URLs',
      () async {
        SharedPreferences.setMockInitialValues({
          'odoo_server_url':
              'https://sanitizer-marsupial-delegator.ngrok-free.dev',
        });
        await StorageService.init();
        expect(
          await StorageService.instance.getServerUrl(),
          'https://9374-117-222-140-113.ngrok-free.app',
        );

        SharedPreferences.setMockInitialValues({
          'odoo_server_url': 'https://9da9-117-222-140-113.ngrok-free.app',
        });
        await StorageService.init();
        expect(
          await StorageService.instance.getServerUrl(),
          'https://9374-117-222-140-113.ngrok-free.app',
        );

        SharedPreferences.setMockInitialValues({
          'odoo_server_url': 'https://custom.odoo.company.com',
        });
        await StorageService.init();
        expect(
          await StorageService.instance.getServerUrl(),
          'https://custom.odoo.company.com',
        );
      },
    );
  });

  group('AttachmentUrlBuilder & MessageAttachment Security Tests', () {
    test(
      'constructs exact {BASE_URL}/web/content/{att.id}?access_token={token} URL',
      () {
        final url = AttachmentUrlBuilder.buildAttachmentUrl(
          attachmentId: 452,
          accessToken: 'tok_abc+123/xyz',
          baseUrl: 'https://0197-117-204-118-204.ngrok-free.app/',
        );
        expect(
          url,
          'https://0197-117-204-118-204.ngrok-free.app/web/content/452?access_token=tok_abc%2B123%2Fxyz',
        );
      },
    );

    test(
      'MessageAttachment parses access_token and omits it from persisted JSON cache',
      () {
        final att = MessageAttachment.fromJson({
          'id': 88,
          'name': 'report.pdf',
          'mimetype': 'application/pdf',
          'access_token': 'secret_att_token_999',
          'file_size': 20480,
          'message_id': 500,
          'duration_seconds': 75,
        });

        expect(att.id, 88);
        expect(att.accessToken, 'secret_att_token_999');
        expect(att.messageId, 500);
        expect(att.formattedDuration, '01:15');
        expect(
          att.resolveUrl(),
          contains('/web/content/88?access_token=secret_att_token_999'),
        );

        final cachedJson = att.toJson();
        expect(cachedJson.containsKey('access_token'), isFalse);
        expect(cachedJson.toString().contains('secret_att_token_999'), isFalse);
      },
    );

    test(
      'extracts embedded access_token from backend URL and redacts tokens in logs',
      () {
        const raw =
            'https://0197-117-204-118-204.ngrok-free.app/web/content/77?access_token=my_secret_token&download=true';
        expect(
          AttachmentUrlBuilder.extractAccessTokenFromUrl(raw),
          'my_secret_token',
        );
        final redacted = AttachmentUrlBuilder.redactAccessToken(raw);
        expect(redacted, contains('access_token=***'));
        expect(redacted.contains('my_secret_token'), isFalse);
      },
    );
  });

  group('AttachmentService Network Media & Error Handling Tests', () {
    test(
      'loadImageBytes fetches binary image using {BASE_URL}/web/content/{id}?access_token={token}',
      () async {
        final pngMagic = Uint8List.fromList([
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
        ]);
        final adapter = _BinaryMockAdapter((options) async {
          return ResponseBody.fromBytes(
            pngMagic,
            200,
            headers: {
              Headers.contentTypeHeader: ['image/png'],
            },
          );
        });

        final dio = Dio();
        dio.httpClientAdapter = adapter;
        final svc = AttachmentService.forTesting(
          dioClient: DioClient.withDio(dio),
        );

        final att = MessageAttachment(
          id: 301,
          filename: 'photo.png',
          mimetype: 'image/png',
          accessToken: 'live_img_token_123',
        );

        final bytes = await svc.loadImageBytes(att);
        expect(bytes, equals(pngMagic));
        expect(adapter.captured.length, 1);
        expect(
          adapter.captured.first.uri.toString(),
          contains('/web/content/301?access_token=live_img_token_123'),
        );
      },
    );

    test(
      'loadImageBytes rejects HTML login redirect disguised as image',
      () async {
        final adapter = _BinaryMockAdapter((_) async {
          return ResponseBody.fromString(
            '<!DOCTYPE html><html><body>Login required</body></html>',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html'],
            },
          );
        });

        final dio = Dio();
        dio.httpClientAdapter = adapter;
        final svc = AttachmentService.forTesting(
          dioClient: DioClient.withDio(dio),
        );

        final att = MessageAttachment(
          id: 302,
          filename: 'expired.jpg',
          mimetype: 'image/jpeg',
          accessToken: 'expired_token',
        );

        final bytes = await svc.loadImageBytes(att);
        expect(bytes, isNull);
      },
    );

    test(
      'loadImageBytes handles 401 unauthorized and 404 invalid attachment cleanly',
      () async {
        final adapter = _BinaryMockAdapter((options) async {
          final isNotFound = options.uri.path.contains('/99999');
          return ResponseBody.fromString(
            isNotFound ? 'Not Found' : 'Unauthorized',
            isNotFound ? 404 : 401,
            headers: {
              Headers.contentTypeHeader: ['text/plain'],
            },
          );
        });

        final dio = Dio();
        dio.httpClientAdapter = adapter;
        final svc = AttachmentService.forTesting(
          dioClient: DioClient.withDio(dio),
        );

        final unauth = await svc.loadImageBytes(
          MessageAttachment(
            id: 303,
            filename: 'private.png',
            mimetype: 'image/png',
            accessToken: 'bad_token',
          ),
        );
        expect(unauth, isNull);

        final missing = await svc.loadImageBytes(
          MessageAttachment(
            id: 99999,
            filename: 'missing.png',
            mimetype: 'image/png',
            accessToken: 'tok',
          ),
        );
        expect(missing, isNull);
      },
    );
  });
}
