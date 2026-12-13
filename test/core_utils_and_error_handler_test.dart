import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspl_odoo/config.dart';
import 'package:nspl_odoo/core/network/api_error_handler.dart';
import 'package:nspl_odoo/core/utils/date_time_utils.dart';
import 'package:nspl_odoo/core/utils/html_utils.dart';
import 'package:nspl_odoo/features/chat/data/services/attachment_service.dart';

void main() {
  group('HtmlUtils Tests', () {
    test('strips HTML tags, preserves line breaks, and decodes entities', () {
      const raw =
          '<p>Hello &amp; welcome!<br/>Line 2 &lt;b&gt;bold&lt;/b&gt;</p><p>&quot;Quoted&quot; &#39;single&#39; &nbsp;end &#128512;</p>';
      final cleaned = HtmlUtils.stripHtml(raw);
      expect(
        cleaned,
        'Hello & welcome!\nLine 2 <b>bold</b>\n"Quoted" \'single\'  end 😀',
      );
    });

    test('escapeHtml encodes special characters and newlines', () {
      expect(
        HtmlUtils.escapeHtml('A & B < C\nLine 2'),
        'A &amp; B &lt; C<br/>Line 2',
      );
    });
  });

  group('DateTimeUtils Tests', () {
    test('parses Odoo UTC string without Z suffix and converts to local', () {
      final parsed = DateTimeUtils.parseOdooDate('2026-03-02 10:30:00');
      expect(parsed, isNotNull);
      expect(parsed!.isUtc, isFalse);
      expect(parsed.toUtc().year, 2026);
      expect(parsed.toUtc().month, 3);
      expect(parsed.toUtc().day, 2);
      expect(parsed.toUtc().hour, 10);
      expect(parsed.toUtc().minute, 30);
    });

    test('returns null for Odoo false/null/empty date markers', () {
      expect(DateTimeUtils.parseOdooDate(null), isNull);
      expect(DateTimeUtils.parseOdooDate(''), isNull);
      expect(DateTimeUtils.parseOdooDate('false'), isNull);
    });

    test('isYesterday handles 1st-of-month boundary accurately', () {
      final marchFirst = DateTime(2026, 3, 1, 9, 0);
      final feb28 = DateTime(2026, 2, 28, 22, 15);
      final feb27 = DateTime(2026, 2, 27, 22, 15);

      expect(DateTimeUtils.isYesterday(feb28, now: marchFirst), isTrue);
      expect(DateTimeUtils.isYesterday(feb27, now: marchFirst), isFalse);
      expect(
        DateTimeUtils.formatChatListTime(feb28, now: marchFirst),
        'Yesterday',
      );
      expect(
        DateTimeUtils.formatDateSeparator(feb28, now: marchFirst),
        'Yesterday',
      );
    });
  });

  group('ApiErrorHandler Tests', () {
    test('safely parses HTML ngrok offline error without throwing', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/login'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/login'),
          statusCode: 404,
          data: '<html><body>ERR_NGROK_3200 offline</body></html>',
        ),
      );
      final msg = ApiErrorHandler.extractDioMessage(err);
      expect(msg.toLowerCase(), contains('offline'));
    });

    test('extracts nested Odoo JSON-RPC error.data.message', () {
      final body = {
        'jsonrpc': '2.0',
        'error': {
          'code': 200,
          'message': 'Odoo Server Error',
          'data': {
            'name': 'odoo.exceptions.AccessError',
            'message': 'You are not allowed to modify this message.',
          },
        },
      };
      expect(
        ApiErrorHandler.extractBodyMessage(body),
        'You are not allowed to modify this message.',
      );
    });

    test('detects Odoo JSON-RPC SessionExpiredException', () {
      final expired = {
        'error': {
          'code': 100,
          'message': 'Odoo Session Expired',
          'data': {'name': 'odoo.http.SessionExpiredException'},
        },
      };
      expect(ApiErrorHandler.isOdooSessionExpired(expired), isTrue);
      expect(
        ApiErrorHandler.isOdooSessionExpired({'result': {}}, statusCode: 401),
        isTrue,
      );
      expect(
        ApiErrorHandler.isOdooSessionExpired({'result': {}}, statusCode: 200),
        isFalse,
      );
    });
  });

  group('Attachment & Security Sanity Tests', () {
    test('sanitizeFilename blocks path traversal and prevents collisions', () {
      final sanitized = AttachmentService.sanitizeFilename(
        '../../etc/passwd?a=1',
        attachmentId: 42,
      );
      expect(sanitized.contains('..'), isFalse);
      expect(sanitized.contains('/'), isFalse);
      expect(sanitized.startsWith('42_'), isTrue);
    });

    test('detects HTML redirect disguised as PDF download', () {
      final htmlBytes = Uint8List.fromList(
        utf8.encode('<!DOCTYPE html><html><body>Login</body></html>'),
      );
      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 ...'));

      expect(
        AttachmentService.looksLikeCorruptedHtmlRedirect(
          htmlBytes,
          expectedMime: 'application/pdf',
        ),
        isTrue,
      );
      expect(
        AttachmentService.looksLikeCorruptedHtmlRedirect(
          pdfBytes,
          expectedMime: 'application/pdf',
          responseContentType: 'application/pdf',
        ),
        isFalse,
      );
    });

    test('CallConfig contains no hardcoded login credentials', () {
      expect(CallConfig.defaultLogin, isEmpty);
      expect(CallConfig.defaultPassword, isEmpty);
      expect(CallConfig.defaultChannelId, 0);
    });
  });
}
