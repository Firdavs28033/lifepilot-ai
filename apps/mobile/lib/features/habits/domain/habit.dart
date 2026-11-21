import 'package:flutter/foundation.dart';

import '../../../core/time/clock.dart';

/// What the user explicitly recorded for a day.
enum HabitMark { done, missed }

/// Display status for one day. Absence of a record is [unknown] —
/// never treated as failure.
enum HabitDayStatus { completed, missed, unknown, notScheduled, upcoming }

@immutable
class Habit {
  const Habit({
    required this.id,
    required this.name,
    required this.weekdays,
    required this.createdOn,
    this.note,
    this.marks = const {},
    this.createdAt,
    this.updatedAt,
  });

  static const maxNameLength = 80;
  static const everyDay = {1, 2, 3, 4, 5, 6, 7};

  final String id;
  final String name;
  final String? note;

  /// Scheduled weekdays, [DateTime.monday] (1) … [DateTime.sunday] (7).
  final Set<int> weekdays;

  /// Date-only; days before this are "not scheduled".
  final DateTime createdOn;

  /// Date-only key → explicit mark.
  final Map<DateTime, HabitMark> marks;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool isScheduledOn(DateTime day) =>
      !LocalDates.dateOnly(day).isBefore(createdOn) && weekdays.contains(day.weekday);

  HabitDayStatus statusOn(DateTime day, {required DateTime today}) {
    final d = LocalDates.dateOnly(day);
    if (d.isAfter(LocalDates.dateOnly(today))) return HabitDayStatus.upcoming;
    if (!isScheduledOn(d)) return HabitDayStatus.notScheduled;
    return switch (marks[d]) {
      HabitMark.done => HabitDayStatus.completed,
      HabitMark.missed => HabitDayStatus.missed,
      null => HabitDayStatus.unknown,
    };
  }

  /// Consecutive scheduled days completed, counting back from today.
  /// Today not being done yet does not break the streak.
  int currentStreak(DateTime today) {
    var day = LocalDates.dateOnly(today);
    var streak = 0;
    for (var i = 0; i < 400 && !day.isBefore(createdOn); i++) {
      final status = statusOn(day, today: today);
      final isToday = i == 0;
      if (status == HabitDayStatus.completed) {
        streak++;
      } else if (status != HabitDayStatus.notScheduled && !isToday) {
        break;
      }
      day = LocalDates.addDays(day, -1);
    }
    return streak;
  }

  Habit copyWith({
    String? name,
    String? Function()? note,
    Set<int>? weekdays,
    Map<DateTime, HabitMark>? marks,
    DateTime? updatedAt,
  }) => Habit(
    id: id,
    name: name ?? this.name,
    note: note != null ? note() : this.note,
    weekdays: weekdays ?? this.weekdays,
    createdOn: createdOn,
    marks: marks ?? this.marks,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

enum HabitFieldError { nameRequired, nameTooLong, noDaysSelected }

Set<HabitFieldError> validateHabit({required String name, required Set<int> weekdays}) {
  final trimmed = name.trim();
  return {
    if (trimmed.isEmpty) HabitFieldError.nameRequired,
    if (trimmed.length > Habit.maxNameLength) HabitFieldError.nameTooLong,
    if (weekdays.isEmpty) HabitFieldError.noDaysSelected,
  };
}
