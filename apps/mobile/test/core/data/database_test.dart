// Schema, integrity rules and migration safety of the on-device database.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/data/db_codec.dart';
import 'package:lifepilot/core/data/ids.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import '../../helpers/test_app.dart';

Future<void> _insertGoal(AppDatabase db, String id) => db
    .into(db.goals)
    .insert(
      GoalsCompanion.insert(
        id: id,
        title: 'Goal',
        category: 'health',
        status: 'active',
        createdAt: 1,
        updatedAt: 1,
      ),
    );

Future<void> _insertHabit(AppDatabase db, String id) => db
    .into(db.habits)
    .insert(
      HabitsCompanion.insert(
        id: id,
        title: 'Read',
        scheduleMask: 127,
        startDate: '2026-11-01',
        createdAt: 1,
        updatedAt: 1,
      ),
    );

TasksCompanion _task({
  String id = 't1',
  String status = 'open',
  int? completedAt,
  String priority = 'medium',
  int start = 540,
  int? end,
}) => TasksCompanion.insert(
  id: id,
  title: 'Task',
  scheduledDate: '2026-11-21',
  startMinute: start,
  endMinute: Value(end),
  priority: priority,
  category: 'work',
  status: status,
  completedAt: Value(completedAt),
  createdAt: 1,
  updatedAt: 1,
);

void main() {
  group('schema', () {
    test('creates all tables, indexes, version 1 and enables foreign keys', () async {
      final db = testDatabase();
      final names = await db
          .customSelect("SELECT name, type FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'")
          .get()
          .then((rows) => {for (final r in rows) r.read<String>('name')});
      expect(
        names,
        containsAll([
          'tasks',
          'goals',
          'goal_milestones',
          'habits',
          'habit_records',
          'ix_tasks_date_start',
          'ix_tasks_status',
          'ix_goals_status',
        ]),
      );
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), AppDatabase.currentSchemaVersion);
      final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(fk.read<int>('foreign_keys'), 1);
    });

    test('live schema matches the committed snapshot for the current version', () async {
      final file = File(
        'drift_schemas/app_database/drift_schema_v${AppDatabase.currentSchemaVersion}.json',
      );
      expect(
        file.existsSync(),
        isTrue,
        reason: 'Run `dart run drift_dev make-migrations` after changing the schema.',
      );
      final snapshot = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final expected = <String, List<String>>{
        for (final e in (snapshot['entities'] as List).cast<Map<String, dynamic>>())
          if (e['type'] == 'table')
            (e['data'] as Map<String, dynamic>)['name'] as String: [
              for (final c
                  in ((e['data'] as Map<String, dynamic>)['columns'] as List)
                      .cast<Map<String, dynamic>>())
                c['name'] as String,
            ],
      };
      final db = testDatabase();
      for (final entry in expected.entries) {
        final cols = await db
            .customSelect('PRAGMA table_info(${entry.key})')
            .get()
            .then((rows) => [for (final r in rows) r.read<String>('name')]);
        expect(cols, entry.value, reason: 'columns of ${entry.key}');
      }
    });
  });

  group('integrity constraints', () {
    test('rejects invalid enum values, ranges and inconsistent completion', () async {
      final db = testDatabase();
      Future<void> insert(TasksCompanion c) => db.into(db.tasks).insert(c);
      await expectLater(insert(_task(priority: 'urgent')), throwsA(isA<Exception>()));
      await expectLater(insert(_task(status: 'completed')), throwsA(isA<Exception>()));
      await expectLater(insert(_task(completedAt: 5)), throwsA(isA<Exception>()));
      await expectLater(insert(_task(start: 600, end: 540)), throwsA(isA<Exception>()));
      await expectLater(insert(_task(start: 1440)), throwsA(isA<Exception>()));
      await insert(_task(status: 'completed', completedAt: 5, end: 600));
      expect(await db.select(db.tasks).get(), hasLength(1));
    });

    test('foreign keys: orphans are rejected, deletes cascade', () async {
      final db = testDatabase();
      final orphan = GoalMilestonesCompanion.insert(
        id: 'm0',
        goalId: 'missing',
        title: 'x',
        sortOrder: 0,
        createdAt: 1,
        updatedAt: 1,
      );
      await expectLater(db.into(db.goalMilestones).insert(orphan), throwsA(isA<Exception>()));

      await _insertGoal(db, 'g1');
      for (var i = 0; i < 2; i++) {
        await db
            .into(db.goalMilestones)
            .insert(
              GoalMilestonesCompanion.insert(
                id: 'm$i',
                goalId: 'g1',
                title: 'step $i',
                sortOrder: i,
                createdAt: 1,
                updatedAt: 1,
              ),
            );
      }
      await _insertHabit(db, 'h1');
      await db
          .into(db.habitRecords)
          .insert(
            HabitRecordsCompanion.insert(
              id: 'r1',
              habitId: 'h1',
              recordDate: '2026-11-20',
              status: 'done',
              recordedAt: 1,
            ),
          );

      await (db.delete(db.goals)..where((g) => g.id.equals('g1'))).go();
      await (db.delete(db.habits)..where((h) => h.id.equals('h1'))).go();
      expect(await db.select(db.goalMilestones).get(), isEmpty);
      expect(await db.select(db.habitRecords).get(), isEmpty);
    });

    test('one record per habit and day; milestone order may repeat (schema v2)', () async {
      final db = testDatabase();
      await _insertHabit(db, 'h1');
      HabitRecordsCompanion record(String id) => HabitRecordsCompanion.insert(
        id: id,
        habitId: 'h1',
        recordDate: '2026-11-20',
        status: 'done',
        recordedAt: 1,
      );
      await db.into(db.habitRecords).insert(record('r1'));
      await expectLater(db.into(db.habitRecords).insert(record('r2')), throwsA(isA<Exception>()));

      await _insertGoal(db, 'g1');
      GoalMilestonesCompanion ms(String id) => GoalMilestonesCompanion.insert(
        id: id,
        goalId: 'g1',
        title: 'x',
        sortOrder: 0,
        createdAt: 1,
        updatedAt: 1,
      );
      // Schema v2: two devices may add milestones with the same sort order concurrently;
      // both are kept (display order is sort order, then id).
      await db.into(db.goalMilestones).insert(ms('a'));
      await db.into(db.goalMilestones).insert(ms('b'));
      expect(await db.select(db.goalMilestones).get(), hasLength(2));
    });
  });

  group('migrations and file safety', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('lifepilot_db_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('reopening an existing database keeps data (no reset on startup)', () async {
      final file = File('${dir.path}/lifepilot.sqlite');
      var db = AppDatabase(NativeDatabase(file));
      await db.into(db.tasks).insert(_task());
      await db.close();

      db = AppDatabase(NativeDatabase(file));
      expect(await db.select(db.tasks).get(), hasLength(1));
      final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(fk.read<int>('foreign_keys'), 1);
      await db.close();
    });

    test('a database from a newer app version is refused, not rebuilt', () async {
      final file = File('${dir.path}/lifepilot.sqlite');
      final db = AppDatabase(NativeDatabase(file));
      await db.into(db.tasks).insert(_task());
      await db.close();

      final sqlite = raw.sqlite3.open(file.path)..execute('PRAGMA user_version = 99');
      sqlite.close();

      final newer = AppDatabase(NativeDatabase(file));
      await expectLater(newer.select(newer.tasks).get(), throwsA(isA<Object>()));
      await newer.close();

      // The user's data and version are untouched.
      final check = raw.sqlite3.open(file.path);
      expect(check.select('SELECT COUNT(*) AS n FROM tasks').first['n'], 1);
      expect(check.select('PRAGMA user_version').first['user_version'], 99);
      check.close();
    });

    test('an unknown upgrade step fails loudly instead of dropping data', () async {
      final file = File('${dir.path}/lifepilot.sqlite');
      final db = AppDatabase(NativeDatabase(file));
      await db.into(db.tasks).insert(_task());
      await db.close();
      final sqlite = raw.sqlite3.open(file.path)..execute('PRAGMA user_version = 0');
      sqlite.close();

      // Version 0 → 1 has no step (1 is the first schema): the open must fail and the
      // existing rows must survive.
      final reopened = AppDatabase(NativeDatabase(file));
      await expectLater(reopened.select(reopened.tasks).get(), throwsA(isA<Object>()));
      await reopened.close();
      final check = raw.sqlite3.open(file.path);
      expect(check.select('SELECT COUNT(*) AS n FROM tasks').first['n'], 1);
      check.close();
    });
  });

  group('codecs and ids', () {
    test('floating dates and minutes round-trip; instants are UTC milliseconds', () {
      final local = DateTime(2026, 3, 29, 23, 45);
      expect(DbCodec.date(local), '2026-03-29');
      expect(DbCodec.minuteOfDay(local), 23 * 60 + 45);
      expect(DbCodec.atMinute('2026-03-29', 23 * 60 + 45), local);
      final instant = DateTime.utc(2026, 11, 21, 9, 30, 15, 250);
      expect(DbCodec.parseInstant(DbCodec.instant(instant)), instant);
      expect(() => DbCodec.parseDate('2026/03/29'), throwsFormatException);
    });

    test('UUID v4 ids are well-formed and unique', () {
      final ids = {for (var i = 0; i < 2000; i++) newUuid()};
      expect(ids, hasLength(2000));
      final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      expect(ids.every(re.hasMatch), isTrue);
    });
  });
}
