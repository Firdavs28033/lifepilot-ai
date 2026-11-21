import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../preferences/app_preferences.dart';

/// Locale-aware formatting helpers. Always format through these so dates,
/// numbers and times follow the active language and the 12/24-hour preference.
abstract final class LifeFormat {
  static String _locale(BuildContext context) => Localizations.localeOf(context).toLanguageTag();

  /// e.g. "Saturday, 21 November" / "shanba, 21-noyabr" / "суббота, 21 ноября".
  static String fullDate(BuildContext context, DateTime date) =>
      DateFormat.MMMMEEEEd(_locale(context)).format(date);

  /// e.g. "21 Nov".
  static String shortDate(BuildContext context, DateTime date) =>
      DateFormat.MMMd(_locale(context)).format(date);

  /// e.g. "Nov 2026".
  static String monthYear(BuildContext context, DateTime date) =>
      DateFormat.yMMMM(_locale(context)).format(date);

  /// Narrow weekday, e.g. "S" / "Sh" / "С" (locale data decides).
  static String weekdayShort(BuildContext context, DateTime date) =>
      DateFormat.E(_locale(context)).format(date);

  static String time(BuildContext context, DateTime value) =>
      timeOfDay(context, TimeOfDay.fromDateTime(value));

  static String timeOfDay(BuildContext context, TimeOfDay value) => MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(value, alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));

  static String minutesOfDay(BuildContext context, int minutes) =>
      timeOfDay(context, TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));

  /// Locale-sensitive percentage, e.g. "67%" / "67 %".
  static String percent(BuildContext context, double fraction) =>
      NumberFormat.percentPattern(_locale(context)).format(fraction);

  static String number(BuildContext context, num value) =>
      NumberFormat.decimalPattern(_locale(context)).format(value);

  /// First day of week (1 = Monday … 7 = Sunday) from the preference or the locale.
  static int firstWeekday(BuildContext context, WeekStartPreference preference) {
    switch (preference) {
      case WeekStartPreference.monday:
        return DateTime.monday;
      case WeekStartPreference.sunday:
        return DateTime.sunday;
      case WeekStartPreference.saturday:
        return DateTime.saturday;
      case WeekStartPreference.locale:
        // MaterialLocalizations: 0 = Sunday … 6 = Saturday.
        final index = MaterialLocalizations.of(context).firstDayOfWeekIndex;
        return index == 0 ? DateTime.sunday : index;
    }
  }
}

/// Resolves the 24-hour flag from the preference and the platform value.
bool resolveUse24h(TimeFormatPreference preference, {required bool platformValue}) =>
    switch (preference) {
      TimeFormatPreference.system => platformValue,
      TimeFormatPreference.h12 => false,
      TimeFormatPreference.h24 => true,
    };
