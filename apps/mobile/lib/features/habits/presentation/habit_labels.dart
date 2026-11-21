import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/habit.dart';

String habitStatusLabel(AppLocalizations l10n, HabitDayStatus s) => switch (s) {
  HabitDayStatus.completed => l10n.habitStatusCompleted,
  HabitDayStatus.missed => l10n.habitStatusMissed,
  HabitDayStatus.unknown => l10n.habitStatusUnknown,
  HabitDayStatus.notScheduled => l10n.habitStatusNotScheduled,
  HabitDayStatus.upcoming => l10n.habitStatusUpcoming,
};

/// Supportive palette: "missed" uses warning (not danger); "unknown" is neutral.
LifeTone habitStatusTone(HabitDayStatus s) => switch (s) {
  HabitDayStatus.completed => LifeTone.success,
  HabitDayStatus.missed => LifeTone.warning,
  HabitDayStatus.unknown => LifeTone.neutral,
  HabitDayStatus.notScheduled => LifeTone.neutral,
  HabitDayStatus.upcoming => LifeTone.neutral,
};

IconData habitStatusIcon(HabitDayStatus s) => switch (s) {
  HabitDayStatus.completed => Icons.check,
  HabitDayStatus.missed => Icons.remove,
  HabitDayStatus.unknown => Icons.question_mark,
  HabitDayStatus.notScheduled => Icons.horizontal_rule,
  HabitDayStatus.upcoming => Icons.schedule,
};

/// Short weekday name for 1 (Monday) … 7 (Sunday) in the active locale.
String weekdayName(BuildContext context, int weekday) =>
    // 1 January 2024 was a Monday.
    LifeFormat.weekdayShort(context, DateTime(2024, 1, weekday));

/// Weekdays in display order, starting at [firstWeekday].
List<int> orderedWeekdays(int firstWeekday) => [
  for (var i = 0; i < 7; i++) (firstWeekday - 1 + i) % 7 + 1,
];

String habitScheduleText(BuildContext context, Habit habit, int firstWeekday) {
  if (habit.weekdays.length == 7) return AppLocalizations.of(context).habitEveryDay;
  return [
    for (final d in orderedWeekdays(firstWeekday))
      if (habit.weekdays.contains(d)) weekdayName(context, d),
  ].join(', ');
}
