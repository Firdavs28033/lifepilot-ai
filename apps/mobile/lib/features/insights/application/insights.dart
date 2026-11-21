import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../goals/goals.dart';
import '../../habits/habits.dart';
import '../../planner/planner.dart';

/// Done / total planned tasks for one day.
class DayCompletion {
  const DayCompletion({required this.date, required this.done, required this.total});

  final DateTime date;
  final int done;
  final int total;

  /// null when nothing was planned (no data — not 0%).
  double? get ratio => total == 0 ? null : done / total;
}

/// Habit records over the last 7 days (scheduled days only).
class HabitConsistency {
  const HabitConsistency({required this.completed, required this.missed, required this.unrecorded});

  final int completed;
  final int missed;
  final int unrecorded;

  /// completed / (completed + missed). Unrecorded days are excluded:
  /// missing data is not treated as failure.
  double? get rate => completed + missed == 0 ? null : completed / (completed + missed);
}

/// Every number on the Insights screen, computed deterministically on device.
/// Formulas are documented in docs/DESIGN_SYSTEM.md (Insights).
class InsightsSnapshot {
  const InsightsSnapshot({
    required this.today,
    required this.week,
    required this.completedThisWeek,
    required this.completedLastWeek,
    required this.habits,
    required this.activeGoals,
    required this.plannedMinutesByCategory,
    required this.tasksWithoutEndTime,
    required this.tasksByCategory,
    required this.habitsDoneToday,
    required this.habitsScheduledToday,
  });

  final DayCompletion today;
  final List<DayCompletion> week;
  final int completedThisWeek;
  final int completedLastWeek;
  final HabitConsistency habits;
  final List<Goal> activeGoals;
  final Map<TaskCategory, int> plannedMinutesByCategory;
  final int tasksWithoutEndTime;
  final Map<TaskCategory, int> tasksByCategory;
  final int habitsDoneToday;
  final int habitsScheduledToday;

  int get tasksThisWeek => week.fold(0, (sum, d) => sum + d.total);

  bool get hasAnyData =>
      tasksThisWeek > 0 ||
      habits.completed + habits.missed > 0 ||
      habits.unrecorded > 0 ||
      activeGoals.isNotEmpty ||
      completedLastWeek > 0;
}

InsightsSnapshot computeInsights({
  required List<PlannerTask> tasks,
  required List<Habit> habits,
  required List<Goal> goals,
  required DateTime now,
  required int firstWeekday,
}) {
  final today = LocalDates.dateOnly(now);
  final weekDays = LocalDates.weekOf(today, firstWeekday);
  final lastWeekStart = LocalDates.addDays(weekDays.first, -7);

  DayCompletion completionOn(DateTime day) {
    final dayTasks = tasks.where((t) => LocalDates.isSameDay(t.start, day));
    return DayCompletion(
      date: day,
      done: dayTasks.where((t) => t.completed).length,
      total: dayTasks.length,
    );
  }

  bool inRange(DateTime d, DateTime start) =>
      !d.isBefore(start) && d.isBefore(LocalDates.addDays(start, 7));

  final thisWeekTasks = tasks.where((t) => inRange(t.date, weekDays.first)).toList();
  final minutes = <TaskCategory, int>{};
  final counts = <TaskCategory, int>{};
  var withoutEnd = 0;
  for (final t in thisWeekTasks) {
    counts[t.category] = (counts[t.category] ?? 0) + 1;
    final duration = t.duration;
    if (duration == null) {
      withoutEnd++;
    } else {
      minutes[t.category] = (minutes[t.category] ?? 0) + duration.inMinutes;
    }
  }

  var completed = 0, missed = 0, unrecorded = 0;
  for (var i = 0; i < 7; i++) {
    final day = LocalDates.addDays(today, -i);
    for (final h in habits) {
      switch (h.statusOn(day, today: today)) {
        case HabitDayStatus.completed:
          completed++;
        case HabitDayStatus.missed:
          missed++;
        case HabitDayStatus.unknown:
          // Today is still in progress, so it is not counted as unrecorded.
          if (i > 0) unrecorded++;
        case HabitDayStatus.notScheduled || HabitDayStatus.upcoming:
          break;
      }
    }
  }

  final scheduledToday = habits.where((h) => h.isScheduledOn(today)).toList();

  return InsightsSnapshot(
    today: completionOn(today),
    week: [for (final d in weekDays) completionOn(d)],
    completedThisWeek: thisWeekTasks.where((t) => t.completed).length,
    completedLastWeek: tasks.where((t) => t.completed && inRange(t.date, lastWeekStart)).length,
    habits: HabitConsistency(completed: completed, missed: missed, unrecorded: unrecorded),
    activeGoals: goals.where((g) => !g.completed).toList(),
    plannedMinutesByCategory: minutes,
    tasksWithoutEndTime: withoutEnd,
    tasksByCategory: counts,
    habitsDoneToday: scheduledToday
        .where((h) => h.statusOn(today, today: today) == HabitDayStatus.completed)
        .length,
    habitsScheduledToday: scheduledToday.length,
  );
}

/// [firstWeekday] comes from the UI (locale + preference), so this is a family.
final insightsProvider = Provider.family<InsightsSnapshot, int>(
  (ref, firstWeekday) => computeInsights(
    tasks: ref.watch(tasksProvider),
    habits: ref.watch(habitsProvider),
    goals: ref.watch(goalsProvider),
    now: ref.watch(clockProvider)(),
    firstWeekday: firstWeekday,
  ),
);
