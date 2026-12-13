/// Utilities for converting Odoo HTML message bodies into clean plain text
/// while preserving line breaks and decoding standard HTML entities.
class HtmlUtils {
  HtmlUtils._();

  static final RegExp _brTag = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final RegExp _blockCloseTag = RegExp(
    r'</(p|div|li|tr|h[1-6])>',
    caseSensitive: false,
  );
  static final RegExp _anyTag = RegExp(r'<[^>]*>');
  static final RegExp _numericEntity = RegExp(r'&#(x?)([0-9a-fA-F]+);');
  static final RegExp _multiNewlines = RegExp(r'\n{3,}');

  /// Strip HTML markup from an Odoo `mail.message` body and decode entities.
  static String stripHtml(String raw) {
    if (raw.isEmpty) return '';

    var text = raw
        .replaceAll(_brTag, '\n')
        .replaceAll(_blockCloseTag, '\n')
        .replaceAll(_anyTag, '');

    text = decodeEntities(text);
    text = text.replaceAll(_multiNewlines, '\n\n');
    return text.trim();
  }

  /// Decode common named and numeric HTML entities.
  static String decodeEntities(String input) {
    if (!input.contains('&')) return input;

    var out = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");

    out = out.replaceAllMapped(_numericEntity, (match) {
      final isHex = (match.group(1) ?? '').isNotEmpty;
      final digits = match.group(2) ?? '';
      final codePoint = int.tryParse(digits, radix: isHex ? 16 : 10);
      if (codePoint == null || codePoint <= 0 || codePoint > 0x10FFFF) {
        return match.group(0) ?? '';
      }
      return String.fromCharCode(codePoint);
    });

    return out;
  }

  /// Escape plain text before wrapping in `<p>` for Odoo HTML fields.
  static String escapeHtml(String plain) {
    return plain
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;')
        .replaceAll('\n', '<br/>');
  }
}
