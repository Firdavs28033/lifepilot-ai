import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/features/coach/application/coach_controller.dart';
import 'package:lifepilot/features/coach/domain/ai_coach_service.dart';
import 'package:lifepilot/features/goals/application/goals_controller.dart';
import 'package:lifepilot/features/goals/domain/goal.dart';
import 'package:lifepilot/features/habits/application/habits_controller.dart';
import 'package:lifepilot/features/habits/domain/habit.dart';
import 'package:lifepilot/features/insights/application/insights.dart';
import 'package:lifepilot/features/planner/application/tasks_controller.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';

import '../helpers/test_app.dart';

final _day = DateTime(2026, 11, 21); // Saturday (= testNow's date)

DateTime _at(int h, [int m = 0]) => DateTime(_day.year, _day.month, _day.day, h, m);

void main() {
  group('task validation', () {
    test('requires a title and limits its length', () {
      expect(validateTask(title: '  ', start: _at(9)), {TaskFieldError.titleRequired});
      expect(validateTask(title: 'x' * 121, start: _at(9)), {TaskFieldError.titleTooLong});
      expect(validateTask(title: 'Write report', start: _at(9)), isEmpty);
    });

    test('end time must be after start time', () {
      expect(validateTask(title: 'A', start: _at(10), end: _at(9)), {
        TaskFieldError.endNotAfterStart,
      });
      expect(validateTask(title: 'A', start: _at(10), end: _at(10)), {
        TaskFieldError.endNotAfterStart,
      });
      expect(validateTask(title: 'A', start: _at(10), end: _at(11)), isEmpty);
    });

    test('topPriorities returns up to three open tasks, highest priority first', () {
      PlannerTask t(String id, TaskPriority p, int h, {bool done = false}) =>
          PlannerTask(id: id, title: id, start: _at(h), priority: p, completed: done);
      final result = topPriorities([
        t('a', TaskPriority.low, 8),
        t('b', TaskPriority.high, 15),
        t('c', TaskPriority.high, 9),
        t('d', TaskPriority.medium, 7),
        t('e', TaskPriority.high, 6, done: true),
      ]);
      expect(result.map((t) => t.id), ['c', 'b', 'd']);
    });
  });

  group('TasksController (prototype repository)', () {
    test('add, complete, update, delete, restore', () async {
      final c = testContainer();
      final ctl = c.read(tasksProvider.notifier);
      final id = await ctl.add(title: '  Plan week  ', start: _at(9), end: _at(10), notes: ' ');
      final task = c.read(taskByIdProvider(id))!;
      expect(task.title, 'Plan week');
      expect(task.notes, isNull);
      expect(task.duration, const Duration(hours: 1));

      await ctl.setCompleted(id, true);
      expect(c.read(taskByIdProvider(id))!.completed, isTrue);

      await ctl.update(c.read(taskByIdProvider(id))!.copyWith(title: 'Plan the week'));
      expect(c.read(taskByIdProvider(id))!.title, 'Plan the week');

      final before = c.read(taskByIdProvider(id))!;
      await ctl.delete(id);
      expect(c.read(tasksProvider), isEmpty);
      await ctl.restore(before);
      expect(c.read(tasksProvider), hasLength(1));
    });

    test('rejects invalid tasks and sorts a day chronologically', () async {
      final c = testContainer();
      final ctl = c.read(tasksProvider.notifier);
      await expectLater(ctl.add(title: '', start: _at(9)), throwsArgumentError);
      await ctl.add(title: 'Late', start: _at(18));
      await ctl.add(title: 'Early', start: _at(7));
      await ctl.add(title: 'Tomorrow', start: _at(7).add(const Duration(days: 1)));
      expect(c.read(tasksForDayProvider(_day)).map((t) => t.title), ['Early', 'Late']);
    });
  });

  group('goals', () {
    test('validation: title required, target date not in the past', () {
      expect(validateGoal(title: '', today: _day), {GoalFieldError.titleRequired});
      expect(validateGoal(title: 'Run', today: _day, targetDate: DateTime(2026, 11, 20)), {
        GoalFieldError.targetDateInPast,
      });
      expect(validateGoal(title: 'Run', today: _day, targetDate: _day), isEmpty);
    });

    test('progress comes only from milestones; none means no progress value', () {
      const g = Goal(id: 'g', title: 'Run', category: GoalCategory.health);
      expect(g.progress, isNull);
      final withMilestones = g.copyWith(
        milestones: const [
          Milestone(id: '1', title: 'a', done: true),
          Milestone(id: '2', title: 'b'),
        ],
      );
      expect(withMilestones.progress, 0.5);
    });

    test('controller manages milestones and completion explicitly', () async {
      final c = testContainer();
      final ctl = c.read(goalsProvider.notifier);
      final id = await ctl.add(
        title: 'Learn Spanish',
        category: GoalCategory.education,
        milestoneTitles: ['A1', ' ', 'A2'],
      );
      var goal = c.read(goalByIdProvider(id))!;
      expect(goal.milestones.map((m) => m.title), ['A1', 'A2']);
      expect(goal.completed, isFalse);

      await ctl.toggleMilestone(id, goal.milestones.first.id);
      await ctl.addMilestone(id, 'B1');
      goal = c.read(goalByIdProvider(id))!;
      expect(goal.milestonesDone, 1);
      expect(goal.milestones, hasLength(3));
      // Completing every milestone does not silently mark the goal achieved.
      for (final m in goal.milestones.where((m) => !m.done)) {
        await ctl.toggleMilestone(id, m.id);
      }
      expect(c.read(goalByIdProvider(id))!.completed, isFalse);
      await ctl.setCompleted(id, true);
      expect(c.read(goalByIdProvider(id))!.completed, isTrue);
    });
  });

  group('habits', () {
    final created = DateTime(2026, 11, 16); // Monday
    Habit habit({Set<int> days = Habit.everyDay, Map<DateTime, HabitMark> marks = const {}}) =>
        Habit(id: 'h', name: 'Read', weekdays: days, createdOn: created, marks: marks);

    test('day status distinguishes done, missed, unknown, not scheduled and upcoming', () {
      final h = habit(
        days: {DateTime.monday, DateTime.wednesday, DateTime.friday},
        marks: {DateTime(2026, 11, 16): HabitMark.done, DateTime(2026, 11, 18): HabitMark.missed},
      );
      expect(h.statusOn(DateTime(2026, 11, 16), today: _day), HabitDayStatus.completed);
      expect(h.statusOn(DateTime(2026, 11, 17), today: _day), HabitDayStatus.notScheduled);
      expect(h.statusOn(DateTime(2026, 11, 18), today: _day), HabitDayStatus.missed);
      expect(h.statusOn(DateTime(2026, 11, 20), today: _day), HabitDayStatus.unknown);
      expect(h.statusOn(DateTime(2026, 11, 15), today: _day), HabitDayStatus.notScheduled);
      expect(h.statusOn(DateTime(2026, 11, 23), today: _day), HabitDayStatus.upcoming);
    });

    test('streak counts consecutive done days; today not done yet does not break it', () {
      final h = habit(
        marks: {
          DateTime(2026, 11, 18): HabitMark.done,
          DateTime(2026, 11, 19): HabitMark.done,
          DateTime(2026, 11, 20): HabitMark.done,
        },
      );
      expect(h.currentStreak(_day), 3);
      final withToday = h.copyWith(marks: {...h.marks, _day: HabitMark.done});
      expect(withToday.currentStreak(_day), 4);
    });

    test('streak skips unscheduled days', () {
      final h = habit(
        days: {DateTime.monday, DateTime.wednesday, DateTime.friday},
        marks: {DateTime(2026, 11, 18): HabitMark.done, DateTime(2026, 11, 20): HabitMark.done},
      );
      expect(h.currentStreak(_day), 2);
    });

    test('validation and controller marks; future days cannot be marked', () async {
      expect(validateHabit(name: 'Read', weekdays: {}), {HabitFieldError.noDaysSelected});
      expect(validateHabit(name: ' ', weekdays: {1}), {HabitFieldError.nameRequired});

      final c = testContainer();
      final ctl = c.read(habitsProvider.notifier);
      final id = await ctl.add(name: 'Walk', weekdays: Habit.everyDay);
      await ctl.toggleToday(id, true);
      expect(c.read(habitByIdProvider(id))!.statusOn(_day, today: _day), HabitDayStatus.completed);
      await ctl.toggleToday(id, false);
      expect(c.read(habitByIdProvider(id))!.statusOn(_day, today: _day), HabitDayStatus.unknown);
      await ctl.setMark(id, DateTime(2026, 11, 25), HabitMark.done);
      expect(c.read(habitByIdProvider(id))!.marks, isEmpty);
    });
  });

  group('AI coach (Phase 02: unavailable)', () {
    test('a sent message is kept locally and reported as unanswered', () async {
      final c = testContainer();
      expect(c.read(aiCoachServiceProvider).isAvailable, isFalse);
      await c.read(coachControllerProvider.notifier).send('  Help me plan my day.  ');
      final state = c.read(coachControllerProvider);
      expect(state.messages.single.text, 'Help me plan my day.');
      expect(state.messages.single.role, CoachRole.user);
      expect(state.error, CoachError.unavailable);
      expect(state.sending, isFalse);
    });

    test('blank messages are ignored and clear resets', () async {
      final c = testContainer();
      final ctl = c.read(coachControllerProvider.notifier);
      await ctl.send('   ');
      expect(c.read(coachControllerProvider).messages, isEmpty);
      await ctl.send('Hi');
      ctl.clear();
      expect(c.read(coachControllerProvider).messages, isEmpty);
      expect(c.read(coachControllerProvider).error, isNull);
    });
  });

  group('insights', () {
    test('no data means no numbers', () {
      final s = computeInsights(
        tasks: const [],
        habits: const [],
        goals: const [],
        now: testNow,
        firstWeekday: DateTime.monday,
      );
      expect(s.hasAnyData, isFalse);
      expect(s.today.ratio, isNull);
      expect(s.habits.rate, isNull);
      expect(s.week.every((d) => d.ratio == null), isTrue);
    });

    test('computes completion, planned time and habit consistency deterministically', () {
      final tasks = [
        PlannerTask(id: '1', title: 'a', start: _at(9), end: _at(10, 30), completed: true),
        PlannerTask(
          id: '2',
          title: 'b',
          start: _at(11),
          category: TaskCategory.work,
          priority: TaskPriority.high,
        ),
        // Last week (Monday-start week begins 16 Nov).
        PlannerTask(id: '3', title: 'c', start: DateTime(2026, 11, 12, 9), completed: true),
      ];
      final habit = Habit(
        id: 'h',
        name: 'Read',
        weekdays: Habit.everyDay,
        createdOn: DateTime(2026, 11, 17),
        marks: {DateTime(2026, 11, 18): HabitMark.done, DateTime(2026, 11, 19): HabitMark.missed},
      );
      final s = computeInsights(
        tasks: tasks,
        habits: [habit],
        goals: const [],
        now: testNow,
        firstWeekday: DateTime.monday,
      );
      expect(s.today.done, 1);
      expect(s.today.total, 2);
      expect(s.today.ratio, 0.5);
      expect(s.completedThisWeek, 1);
      expect(s.completedLastWeek, 1);
      expect(s.plannedMinutesByCategory, {TaskCategory.personal: 90});
      expect(s.tasksWithoutEndTime, 1);
      expect(s.tasksByCategory, {TaskCategory.personal: 1, TaskCategory.work: 1});
      // 17th, 20th unrecorded (today excluded); 18th done; 19th missed.
      expect(s.habits.completed, 1);
      expect(s.habits.missed, 1);
      expect(s.habits.unrecorded, 2);
      expect(s.habits.rate, 0.5);
    });
  });
}
