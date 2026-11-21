import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Source of "now". Override in tests for deterministic greetings, dates and streaks.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Date-only helpers. All dates are local; time-of-day is discarded.
abstract final class LocalDates {
  static DateTime dateOnly(DateTime value) => DateTime(value.year, value.month, value.day);

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Adds whole calendar days (DST-safe: uses calendar fields, not hours).
  static DateTime addDays(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  /// Start of the week containing [date]. [firstWeekday] uses
  /// [DateTime.monday]..[DateTime.sunday] (1..7).
  static DateTime startOfWeek(DateTime date, int firstWeekday) {
    final day = dateOnly(date);
    final offset = (day.weekday - firstWeekday) % 7;
    return addDays(day, -offset);
  }

  /// The 7 dates of the week containing [date].
  static List<DateTime> weekOf(DateTime date, int firstWeekday) {
    final start = startOfWeek(date, firstWeekday);
    return [for (var i = 0; i < 7; i++) addDays(start, i)];
  }

  /// Minutes after midnight for [value].
  static int minutesOfDay(DateTime value) => value.hour * 60 + value.minute;
}

/// Part of day used for greetings. Boundaries: 05:00, 12:00, 18:00.
enum DayPart { morning, afternoon, evening }

DayPart dayPartFor(DateTime localTime) {
  final hour = localTime.hour;
  if (hour >= 5 && hour < 12) return DayPart.morning;
  if (hour >= 12 && hour < 18) return DayPart.afternoon;
  return DayPart.evening;
}
