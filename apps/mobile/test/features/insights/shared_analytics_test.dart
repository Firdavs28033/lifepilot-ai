// The backend computes AI review facts (services/backend/app/modules/intelligence/analytics.py);
// the app computes its own Insights and streaks. Both read the same synthetic fixture so the
// numbers a user sees in the app and in an AI review cannot drift apart.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/time/clock.dart';
import 'package:lifepilot/features/habits/data/habit_repository.dart';
import 'package:lifepilot/features/habits/domain/habit.dart';
import 'package:lifepilot/features/insights/application/insights.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';

DateTime _date(String iso) => DateTime.parse(iso);

void main() {
  final fixture = jsonDecode(
    File('../../services/backend/tests/fixtures/analytics_shared.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final asOf = _date(fixture['as_of'] as String);
  final expected = fixture['expected'] as Map<String, dynamic>;

  final tasks = [
    for (final t in (fixture['tasks'] as List).cast<Map<String, dynamic>>())
      PlannerTask(
        id: t['id'] as String,
        title: t['title'] as String,
        start: _date(t['scheduled_date'] as String)
            .add(Duration(minutes: t['start_minute'] as int)),
        end: t['end_minute'] == null
            ? null
            : _date(t['scheduled_date'] as String).add(Duration(minutes: t['end_minute'] as int)),
        priority: TaskPriority.values.byName(t['priority'] as String),
        category: TaskCategory.values.byName(t['category'] as String),
        completed: t['status'] == 'completed',
      ),
  ];
  final records = (fixture['records'] as List).cast<Map<String, dynamic>>();
  final habits = [
    for (final h in (fixture['habits'] as List).cast<Map<String, dynamic>>())
      Habit(
        id: h['id'] as String,
        name: h['title'] as String,
        weekdays: maskToWeekdays(h['schedule_mask'] as int),
        createdOn: _date(h['start_date'] as String),
        marks: {
          for (final r in records.where((r) => r['habit_id'] == h['id']))
            _date(r['record_date'] as String): r['status'] == 'done'
                ? HabitMark.done
                : HabitMark.missed,
        },
      ),
  ];

  test('daily task completion matches the backend', () {
    final daily = expected['daily'] as Map<String, dynamic>;
    final snap = computeInsights(
      tasks: tasks,
      habits: habits,
      goals: const [],
      now: asOf.add(const Duration(hours: 21)),
      firstWeekday: DateTime.monday,
    );
    expect(snap.today.total, daily['planned']);
    expect(snap.today.done, daily['completed']);
    expect(snap.today.ratio, closeTo(daily['completion_rate'] as double, 0.0001));

    final today = tasks.where((t) => LocalDates.isSameDay(t.start, asOf));
    expect(
      today.where((t) => t.priority == TaskPriority.high).length,
      daily['high_priority_planned'],
    );
    expect(
      today.where((t) => t.priority == TaskPriority.high && t.completed).length,
      daily['high_priority_completed'],
    );
    expect(
      today.fold<int>(0, (sum, t) => sum + (t.duration?.inMinutes ?? 0)),
      daily['planned_minutes'],
    );
    expect(today.where((t) => t.duration == null).length, daily['tasks_without_duration']);
  });

  test('habit streaks match the backend', () {
    final streaks = expected['streaks'] as Map<String, dynamic>;
    for (final h in habits) {
      expect(h.currentStreak(asOf), streaks[h.id], reason: h.id);
    }
  });

  test('weekly habit check-ins (Monday start, up to today) match the backend', () {
    final week = expected['week_mon_habits'] as Map<String, dynamic>;
    final days = LocalDates.weekOf(asOf, DateTime.monday).where((d) => !d.isAfter(asOf));
    final counts = <HabitDayStatus, int>{};
    for (final h in habits) {
      for (final d in days) {
        final s = h.statusOn(d, today: asOf);
        counts[s] = (counts[s] ?? 0) + 1;
      }
    }
    final done = counts[HabitDayStatus.completed] ?? 0;
    final missed = counts[HabitDayStatus.missed] ?? 0;
    final unrecorded = counts[HabitDayStatus.unknown] ?? 0;
    expect(done + missed + unrecorded, week['scheduled']);
    expect(done, week['done']);
    expect(missed, week['missed']);
    expect(unrecorded, week['unrecorded']);
    // The app's consistency formula (HabitConsistency.rate): done ÷ (done + missed).
    final rate = HabitConsistency(completed: done, missed: missed, unrecorded: unrecorded).rate!;
    expect(rate, closeTo(week['consistency'] as double, 0.0001));
  });
}
