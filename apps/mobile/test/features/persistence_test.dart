// Offline-first persistence: repositories, controllers, restarts, failures.

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/app/bootstrap.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/data/data_error.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/core/time/clock.dart';
import 'package:lifepilot/features/goals/application/goals_controller.dart';
import 'package:lifepilot/features/goals/data/goal_repository.dart';
import 'package:lifepilot/features/goals/domain/goal.dart';
import 'package:lifepilot/features/habits/application/habits_controller.dart';
import 'package:lifepilot/features/habits/data/habit_repository.dart';
import 'package:lifepilot/features/habits/domain/habit.dart';
import 'package:lifepilot/features/insights/application/insights.dart';
import 'package:lifepilot/features/planner/application/tasks_controller.dart';
import 'package:lifepilot/features/planner/data/task_repository.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

DateTime _at(int day, int h, [int m = 0]) => DateTime(2026, 11, day, h, m);

/// Test double: every write fails (e.g. disk full / database locked).
class _FailingTaskRepository implements TaskRepository {
  _FailingTaskRepository(this._inner);

  final TaskRepository _inner;

  @override
  Stream<List<PlannerTask>> watchAll() => _inner.watchAll();
  @override
  Future<List<PlannerTask>> fetchAll() => _inner.fetchAll();
  @override
  Future<List<PlannerTask>> fetchByDate(DateTime day) => _inner.fetchByDate(day);
  @override
  Future<List<PlannerTask>> fetchRange(DateTime from, DateTime to) => _inner.fetchRange(from, to);
  @override
  Future<List<PlannerTask>> fetchUpcoming(DateTime now, {int limit = 20}) =>
      _inner.fetchUpcoming(now, limit: limit);
  @override
  Future<void> upsert(PlannerTask task) => Future.error(const FileSystemException('disk full'));
  @override
  Future<void> delete(String id) => Future.error(const FileSystemException('disk full'));
}

void main() {
  group('task repository', () {
    test('CRUD, ordering, date/week/upcoming queries and UTC timestamps', () async {
      final db = testDatabase();
      final repo = DriftTaskRepository(db);
      final created = DateTime.utc(2026, 11, 20, 8);
      PlannerTask t(String id, DateTime start, {bool done = false, DateTime? end}) => PlannerTask(
        id: id,
        title: id,
        start: start,
        end: end,
        completed: done,
        completedAt: done ? created : null,
        createdAt: created,
        updatedAt: created,
      );
      await repo.upsert(t('late', _at(21, 18)));
      await repo.upsert(t('early', _at(21, 7), end: _at(21, 8, 15)));
      await repo.upsert(t('done', _at(21, 12), done: true));
      await repo.upsert(t('tomorrow', _at(22, 9)));
      await repo.upsert(t('nextWeek', _at(30, 9)));

      expect((await repo.fetchAll()).map((x) => x.id), [
        'early',
        'done',
        'late',
        'tomorrow',
        'nextWeek',
      ]);
      expect((await repo.fetchByDate(DateTime(2026, 11, 21))).map((x) => x.id), [
        'early',
        'done',
        'late',
      ]);
      // Monday-start week of 16–22 Nov.
      expect((await repo.fetchRange(DateTime(2026, 11, 16), DateTime(2026, 11, 23))).length, 4);
      expect((await repo.fetchUpcoming(_at(21, 10))).map((x) => x.id), [
        'late',
        'tomorrow',
        'nextWeek',
      ], reason: 'open tasks from now on; completed and past ones excluded');

      final early = (await repo.fetchByDate(DateTime(2026, 11, 21))).first;
      expect(early.end, _at(21, 8, 15));
      expect(early.createdAt, created);
      expect(early.createdAt!.isUtc, isTrue);
      final done = (await repo.fetchAll()).firstWhere((x) => x.id == 'done');
      expect(done.completed, isTrue);
      expect(done.completedAt, created);

      await repo.upsert(early.copyWith(title: 'Early start'));
      expect((await repo.fetchByDate(DateTime(2026, 11, 21))).first.title, 'Early start');
      await repo.delete('early');
      expect((await repo.fetchAll()).map((x) => x.id), isNot(contains('early')));
    });

    test('watchAll emits after changes', () async {
      final repo = DriftTaskRepository(testDatabase());
      final emissions = <int>[];
      final sub = repo.watchAll().listen((list) => emissions.add(list.length));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await repo.upsert(PlannerTask(id: 'a', title: 'A', start: _at(21, 9)));
      await pumpEventQueue();
      await repo.upsert(PlannerTask(id: 'b', title: 'B', start: _at(21, 10)));
      await pumpEventQueue();
      expect(emissions.first, 0);
      expect(emissions.last, 2);
    });
  });

  group('goal repository', () {
    test('stores milestones with the goal and keeps them in sync', () async {
      final repo = DriftGoalRepository(testDatabase());
      final goal = Goal(
        id: 'g',
        title: 'Run 10 km',
        category: GoalCategory.personalGrowth,
        targetDate: DateTime(2027, 3, 1),
        milestones: const [
          Milestone(id: 'm1', title: '5 km', sortOrder: 0),
          Milestone(id: 'm2', title: '8 km', sortOrder: 1),
        ],
      );
      await repo.upsert(goal);
      var stored = (await repo.fetchAll()).single;
      expect(stored.category, GoalCategory.personalGrowth);
      expect(stored.targetDate, DateTime(2027, 3, 1));
      expect(stored.milestones.map((m) => m.title), ['5 km', '8 km']);
      expect(stored.progress, 0);

      final doneAt = DateTime.utc(2026, 11, 21, 10);
      await repo.upsert(
        stored.copyWith(
          milestones: [stored.milestones.first.copyWith(done: true, completedAt: () => doneAt)],
        ),
      );
      stored = (await repo.fetchAll()).single;
      expect(stored.milestones, hasLength(1), reason: 'removed milestone row is deleted');
      expect(stored.milestones.single.completedAt, doneAt);
      expect(stored.progress, 1);
    });
  });

  group('habit repository', () {
    test('records: set, overwrite, clear; one row per day; streak from stored data', () async {
      final db = testDatabase();
      final repo = DriftHabitRepository(db);
      await repo.upsert(
        Habit(id: 'h', name: 'Read', weekdays: const {1, 3, 5}, createdOn: DateTime(2026, 11, 16)),
      );
      final at = DateTime.utc(2026, 11, 21);
      await repo.setRecord('h', DateTime(2026, 11, 18), HabitMark.done, at: at);
      await repo.setRecord('h', DateTime(2026, 11, 20), HabitMark.missed, at: at);
      await repo.setRecord('h', DateTime(2026, 11, 20), HabitMark.done, at: at); // overwrite
      await repo.setRecord('h', DateTime(2026, 11, 16), HabitMark.done, at: at);
      await repo.setRecord('h', DateTime(2026, 11, 16), null, at: at); // clear

      expect(await db.select(db.habitRecords).get(), hasLength(2));
      final habit = (await repo.fetchAll()).single;
      expect(habit.weekdays, {1, 3, 5});
      expect(habit.marks, {
        DateTime(2026, 11, 18): HabitMark.done,
        DateTime(2026, 11, 20): HabitMark.done,
      });
      expect(habit.statusOn(DateTime(2026, 11, 16), today: _at(21, 9)), HabitDayStatus.unknown);
      expect(habit.currentStreak(_at(21, 9)), 2);
    });

    test('schedule mask round-trips every weekday combination', () {
      for (var mask = 1; mask <= 127; mask++) {
        expect(weekdaysToMask(maskToWeekdays(mask)), mask);
      }
    });
  });

  group('controllers and restarts', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('lifepilot_restart'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('everything survives closing and reopening the database', () async {
      final file = File('${dir.path}/lifepilot.sqlite');

      // --- first "app run" ---
      var db = AppDatabase(NativeDatabase(file));
      var c = testContainer(db: db);
      final taskId = await c
          .read(tasksProvider.notifier)
          .add(title: 'Plan week', start: _at(21, 9), end: _at(21, 10));
      await c.read(tasksProvider.notifier).setCompleted(taskId, true);
      final goalId = await c
          .read(goalsProvider.notifier)
          .add(title: 'Learn', category: GoalCategory.education, milestoneTitles: ['A1', 'A2']);
      final firstMs = c.read(goalByIdProvider(goalId))!.milestones.first.id;
      await c.read(goalsProvider.notifier).toggleMilestone(goalId, firstMs);
      await c.read(goalsProvider.notifier).renameMilestone(goalId, firstMs, 'A1 basics');
      final habitId = await c
          .read(habitsProvider.notifier)
          .add(name: 'Walk', weekdays: Habit.everyDay);
      await c.read(habitsProvider.notifier).toggleToday(habitId, true);
      c.dispose();
      await db.close();

      // --- second "app run": same startup path as main() ---
      db = AppDatabase(NativeDatabase(file));
      final overrides = await localDataOverrides(db);
      c = ProviderContainer(
        overrides: [
          ...overrides,
          clockProvider.overrideWithValue(() => testNow),
          preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore()),
        ],
      );
      addTearDown(() async {
        c.dispose();
        await db.close();
      });

      final task = c.read(tasksProvider).single;
      expect(task.id, taskId);
      expect(task.title, 'Plan week');
      expect(task.completed, isTrue);
      expect(task.completedAt, isNotNull);
      final goal = c.read(goalsProvider).single;
      expect(goal.milestones.map((m) => m.title), ['A1 basics', 'A2']);
      expect(goal.milestones.first.done, isTrue);
      expect(goal.progress, 0.5);
      final habit = c.read(habitsProvider).single;
      expect(habit.statusOn(testNow, today: testNow), HabitDayStatus.completed);
      expect(habit.currentStreak(testNow), 1);

      // Analytics read the persisted records.
      final insights = c.read(insightsProvider(DateTime.monday));
      expect(insights.today.done, 1);
      expect(insights.today.total, 1);
      expect(insights.habitsDoneToday, 1);
      expect(insights.plannedMinutesByCategory.values.single, 60);
    });

    test('delete + undo restores the identical row', () async {
      final db = testDatabase();
      final c = testContainer(db: db);
      final ctl = c.read(tasksProvider.notifier);
      final id = await ctl.add(title: 'Call bank', start: _at(21, 11));
      final before = c.read(taskByIdProvider(id))!;
      await ctl.delete(id);
      expect(await DriftTaskRepository(db).fetchAll(), isEmpty);
      await ctl.restore(before);
      final restored = (await DriftTaskRepository(db).fetchAll()).single;
      expect(restored.id, before.id);
      expect(restored.createdAt, before.createdAt);
      expect(restored.title, 'Call bank');
    });

    test('deleting a goal or habit removes its children (no orphans left behind)', () async {
      final db = testDatabase();
      final c = testContainer(db: db);
      final goalId = await c
          .read(goalsProvider.notifier)
          .add(title: 'G', category: GoalCategory.other, milestoneTitles: ['x', 'y']);
      final habitId = await c
          .read(habitsProvider.notifier)
          .add(name: 'H', weekdays: Habit.everyDay);
      await c.read(habitsProvider.notifier).toggleToday(habitId, true);
      await c.read(goalsProvider.notifier).delete(goalId);
      await c.read(habitsProvider.notifier).delete(habitId);
      expect(await db.select(db.goalMilestones).get(), isEmpty);
      expect(await db.select(db.habitRecords).get(), isEmpty);
    });
  });

  group('failures are reported, never silent', () {
    test('a failed write rolls the UI state back to the database and reports it', () async {
      final db = testDatabase();
      final c = testContainer(
        db: db,
        overrides: [
          taskRepositoryProvider.overrideWith(
            (ref) => _FailingTaskRepository(DriftTaskRepository(db)),
          ),
        ],
      );
      final errors = <DataError?>[];
      c.listen(dataErrorProvider, (_, e) => errors.add(e), fireImmediately: false);

      await c.read(tasksProvider.notifier).add(title: 'Will fail', start: _at(21, 9));
      expect(c.read(tasksProvider), isEmpty, reason: 'optimistic task removed after failure');
      expect(errors.single!.kind, DataErrorKind.saveFailed);
    });

    test(
      'a corrupt database file: app starts empty, flags it, and leaves the file intact',
      () async {
        final dir = Directory.systemTemp.createTempSync('lifepilot_corrupt');
        addTearDown(() => dir.deleteSync(recursive: true));
        final file = File('${dir.path}/lifepilot.sqlite')
          ..writeAsStringSync('this is not a sqlite database');
        final before = file.readAsBytesSync();

        final db = AppDatabase(NativeDatabase(file));
        final overrides = await localDataOverrides(db);
        final c = ProviderContainer(overrides: overrides);
        addTearDown(() async {
          c.dispose();
          await db.close().catchError((_) {});
        });

        expect(c.read(startupLoadFailedProvider), isTrue);
        expect(c.read(initialTasksProvider), isEmpty);
        // No destructive fallback: the file is neither deleted nor rewritten.
        expect(file.readAsBytesSync(), before);
      },
    );
  });

  test('all local operations work with networking disabled (offline)', () async {
    await HttpOverrides.runZoned(() async {
      final c = testContainer();
      final id = await c.read(tasksProvider.notifier).add(title: 'Offline task', start: _at(21, 9));
      await c.read(tasksProvider.notifier).setCompleted(id, true);
      final g = await c
          .read(goalsProvider.notifier)
          .add(title: 'Offline goal', category: GoalCategory.other, milestoneTitles: ['a']);
      await c
          .read(goalsProvider.notifier)
          .toggleMilestone(g, c.read(goalByIdProvider(g))!.milestones.single.id);
      final h = await c.read(habitsProvider.notifier).add(name: 'Offline', weekdays: {6});
      await c.read(habitsProvider.notifier).toggleToday(h, true);
      expect(c.read(insightsProvider(DateTime.monday)).today.done, 1);
      expect(c.read(goalByIdProvider(g))!.progress, 1);
    }, createHttpClient: (_) => throw StateError('Network access attempted while offline'));
  });

  group('UI with persistence', () {
    testWidgets('a task added in the app is there after an app restart', (tester) async {
      final db = testDatabase();
      await pumpLifeApp(tester, db: db);
      await scrollAndTap(tester, find.byKey(const Key('qa-task')));
      await tester.enterText(find.byKey(const Key('task-title')), 'Persisted task');
      await tester.tap(find.byKey(const Key('task-save')));
      await tester.pumpAndSettle();

      // "Restart": tear the app down and boot again from the same database.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await pumpLifeApp(tester, db: db, onboarded: true);
      expect(find.text('Persisted task'), findsWidgets);
      expect(find.text('0 of 1 tasks done'), findsOneWidget);
    });

    testWidgets('milestones can be renamed and removed from the goal screen', (tester) async {
      final db = testDatabase();
      await pumpLifeApp(
        tester,
        db: db,
        seed: (db) => DriftGoalRepository(db).upsert(
          const Goal(
            id: 'g',
            title: 'Run a race',
            category: GoalCategory.health,
            milestones: [
              Milestone(id: 'm1', title: '5 km', sortOrder: 0),
              Milestone(id: 'm2', title: '8 km', sortOrder: 1),
            ],
          ),
        ),
      );
      await scrollAndTap(tester, find.text('1 active goal'));
      await tester.tap(find.text('Run a race'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('milestone-menu-m1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('milestone-rename-input')), '5 km easy');
      await tester.tap(find.byKey(const Key('milestone-rename-save')));
      await tester.pumpAndSettle();
      expect(find.text('5 km easy'), findsOneWidget);

      await tester.tap(find.byKey(const Key('milestone-menu-m2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove milestone'));
      await tester.pumpAndSettle();
      expect(find.text('8 km'), findsNothing);
      expect(find.text('0 of 1 milestones'), findsWidgets);

      final stored = (await tester.runAsync(() => DriftGoalRepository(db).fetchAll()))!.single;
      expect(stored.milestones.map((m) => m.title), ['5 km easy']);
    });
  });
}
