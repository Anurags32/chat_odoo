import 'package:intl/intl.dart';

/// Utilities for parsing Odoo timestamps (UTC) and formatting local dates/times.
class DateTimeUtils {
  DateTimeUtils._();

  /// Parse an Odoo timestamp string into local [DateTime].
  ///
  /// Odoo commonly returns timestamps without a timezone suffix in UTC
  /// (e.g. `"2026-03-02 04:16:41"` or `"2026-03-02T04:16:41"`).
  /// When no explicit timezone offset (`Z` or `±HH:MM`) is present, the value
  /// is treated as UTC and converted to local time.
  static DateTime? parseOdooDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == 'false' || trimmed == 'null') return null;

    final normalized = trimmed.contains(' ') && !trimmed.contains('T')
        ? trimmed.replaceFirst(' ', 'T')
        : trimmed;

    final hasTimezone =
        normalized.endsWith('Z') ||
        normalized.endsWith('z') ||
        RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(normalized);

    final parsed = DateTime.tryParse(hasTimezone ? normalized : '${normalized}Z');
    return parsed?.toLocal();
  }

  /// Calendar-day equality (ignores hours/minutes/seconds).
  static bool isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// True when [date] falls on yesterday's local calendar date relative to [now].
  static bool isYesterday(DateTime date, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final yesterday = DateTime(ref.year, ref.month, ref.day)
        .subtract(const Duration(days: 1));
    return isSameDay(date, yesterday);
  }

  /// Format conversation list trailing timestamp (WhatsApp style).
  static String formatChatListTime(DateTime? date, {DateTime? now}) {
    if (date == null) return '';
    final local = date.toLocal();
    final ref = now ?? DateTime.now();
    if (isSameDay(local, ref)) {
      return DateFormat('h:mm a').format(local);
    }
    if (isYesterday(local, now: ref)) {
      return 'Yesterday';
    }
    final diffDays = DateTime(ref.year, ref.month, ref.day)
        .difference(DateTime(local.year, local.month, local.day))
        .inDays;
    if (diffDays > 0 && diffDays < 7) {
      return DateFormat('EEE').format(local);
    }
    return DateFormat('dd/MM/yy').format(local);
  }

  /// Format chat day divider pill ("Today", "Yesterday", or "MMMM d, yyyy").
  static String formatDateSeparator(DateTime date, {DateTime? now}) {
    final local = date.toLocal();
    final ref = now ?? DateTime.now();
    if (isSameDay(local, ref)) return 'Today';
    if (isYesterday(local, now: ref)) return 'Yesterday';
    if (local.year == ref.year) {
      return DateFormat('EEEE, MMM d').format(local);
    }
    return DateFormat('MMMM d, yyyy').format(local);
  }

  /// Format individual message bubble time ("3:45 PM").
  static String formatMessageTime(String rawDate) {
    final parsed = parseOdooDate(rawDate);
    if (parsed == null) return '';
    return DateFormat('h:mm a').format(parsed);
  }

  /// Format last-seen label for chat header / contact sheet.
  static String formatLastSeen(DateTime? lastActivity, {DateTime? now}) {
    if (lastActivity == null) return 'offline';
    final local = lastActivity.toLocal();
    final ref = now ?? DateTime.now();
    if (isSameDay(local, ref)) {
      return 'last seen today at ${DateFormat('h:mm a').format(local)}';
    }
    if (isYesterday(local, now: ref)) {
      return 'last seen yesterday at ${DateFormat('h:mm a').format(local)}';
    }
    return 'last seen ${DateFormat('MMM d, h:mm a').format(local)}';
  }
}
