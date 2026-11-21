/// Storage encodings shared by all local tables (see docs/DATABASE_SCHEMA.md).
///
/// * Calendar dates are **floating local dates**: `YYYY-MM-DD`, no time zone.
/// * Times of day are minutes after local midnight (0–1439).
/// * Instants are Unix epoch milliseconds in UTC.
abstract final class DbCodec {
  static String date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  /// Parses `YYYY-MM-DD` into a local date at midnight. Throws [FormatException]
  /// for anything else, so corrupt rows surface as errors instead of wrong data.
  static DateTime parseDate(String value) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (m == null) throw FormatException('Invalid stored date', value);
    return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
  }

  static int minuteOfDay(DateTime value) => value.hour * 60 + value.minute;

  /// Combines a stored date and minute-of-day into a local [DateTime].
  static DateTime atMinute(String date, int minute) {
    final d = parseDate(date);
    return DateTime(d.year, d.month, d.day, minute ~/ 60, minute % 60);
  }

  static int instant(DateTime value) => value.toUtc().millisecondsSinceEpoch;

  static DateTime parseInstant(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
}
