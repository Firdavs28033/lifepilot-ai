// dart format width=80
// ignore_for_file: unused_local_variable, unused_import
import 'package:drift/drift.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('simple database migrations', () {
    // These simple tests verify all possible schema updates with a simple (no
    // data) migration. This is a quick way to ensure that written database
    // migrations properly alter the schema.
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      group('from $fromVersion', () {
        for (final toVersion in versions.skip(i + 1)) {
          test('to $toVersion', () async {
            final schema = await verifier.schemaAt(fromVersion);
            final db = AppDatabase(schema.newConnection());
            await verifier.migrateAndValidate(db, toVersion);
            await db.close();
          });
        }
      });
    }
  });

  // Schema v2 (Phase 05): every stored row survives; new sync columns start at 0;
  // milestones are copied by the table rebuild; habit record ids become deterministic.
  test(
    'migration from v1 to v2 keeps every row and derives record ids',
    () async {
      const goalId = 'g0000000-0000-4000-8000-000000000001';
      const habitId = 'b0b0b0b0-0000-4000-8000-000000000001';
      final oldTasksData = [
        const v1.TasksData(
          id: 't1',
          title: 'Write report',
          description: 'quarterly',
          scheduledDate: '2026-11-21',
          startMinute: 540,
          endMinute: 600,
          priority: 'high',
          category: 'work',
          status: 'completed',
          completedAt: 1700000000000,
          createdAt: 1600000000000,
          updatedAt: 1700000000000,
        ),
      ];
      final expectedNewTasksData = [
        const v2.TasksData(
          id: 't1',
          title: 'Write report',
          description: 'quarterly',
          scheduledDate: '2026-11-21',
          startMinute: 540,
          endMinute: 600,
          priority: 'high',
          category: 'work',
          status: 'completed',
          completedAt: 1700000000000,
          createdAt: 1600000000000,
          updatedAt: 1700000000000,
          serverVersion: 0,
        ),
      ];
      final oldGoalsData = [
        const v1.GoalsData(
          id: goalId,
          title: 'Marathon',
          category: 'health',
          status: 'active',
          createdAt: 1,
          updatedAt: 2,
        ),
      ];
      final expectedNewGoalsData = [
        const v2.GoalsData(
          id: goalId,
          title: 'Marathon',
          category: 'health',
          status: 'active',
          createdAt: 1,
          updatedAt: 2,
          serverVersion: 0,
        ),
      ];
      final oldGoalMilestonesData = [
        for (final (i, title) in ['5 km', '10 km'].indexed)
          v1.GoalMilestonesData(
            id: 'm$i',
            goalId: goalId,
            title: title,
            isDone: i == 0 ? 1 : 0, // schema snapshots store booleans as 0/1
            completedAt: i == 0 ? 5 : null,
            sortOrder: i,
            createdAt: 3,
            updatedAt: 4,
          ),
      ];
      final expectedNewGoalMilestonesData = [
        for (final (i, title) in ['5 km', '10 km'].indexed)
          v2.GoalMilestonesData(
            id: 'm$i',
            goalId: goalId,
            title: title,
            isDone: i == 0 ? 1 : 0, // schema snapshots store booleans as 0/1
            completedAt: i == 0 ? 5 : null,
            sortOrder: i,
            createdAt: 3,
            updatedAt: 4,
            serverVersion: 0,
          ),
      ];
      final oldHabitsData = [
        const v1.HabitsData(
          id: habitId,
          title: 'Read',
          scheduleMask: 127,
          startDate: '2026-11-01',
          status: 'active',
          createdAt: 1,
          updatedAt: 1,
        ),
      ];
      final expectedNewHabitsData = [
        const v2.HabitsData(
          id: habitId,
          title: 'Read',
          scheduleMask: 127,
          startDate: '2026-11-01',
          status: 'active',
          createdAt: 1,
          updatedAt: 1,
          serverVersion: 0,
        ),
      ];
      final oldHabitRecordsData = [
        const v1.HabitRecordsData(
          id: 'random-legacy-id',
          habitId: habitId,
          recordDate: '2026-11-21',
          status: 'done',
          recordedAt: 9,
        ),
      ];
      // Same id as Python uuid.uuid5(namespace, f"{habit_id}:{date}") on the server.
      final expectedNewHabitRecordsData = [
        const v2.HabitRecordsData(
          id: '9ff89259-8dd1-58f4-9d2f-fee7b9f04274',
          habitId: habitId,
          recordDate: '2026-11-21',
          status: 'done',
          recordedAt: 9,
          serverVersion: 0,
        ),
      ];

      await verifier.testWithDataIntegrity(
        oldVersion: 1,
        newVersion: 2,
        createOld: v1.DatabaseAtV1.new,
        createNew: v2.DatabaseAtV2.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insertAll(oldDb.tasks, oldTasksData);
          batch.insertAll(oldDb.goals, oldGoalsData);
          batch.insertAll(oldDb.goalMilestones, oldGoalMilestonesData);
          batch.insertAll(oldDb.habits, oldHabitsData);
          batch.insertAll(oldDb.habitRecords, oldHabitRecordsData);
        },
        validateItems: (newDb) async {
          expect(await newDb.select(newDb.tasks).get(), expectedNewTasksData);
          expect(await newDb.select(newDb.goals).get(), expectedNewGoalsData);
          expect(
            await newDb.select(newDb.goalMilestones).get(),
            expectedNewGoalMilestonesData,
          );
          expect(await newDb.select(newDb.habits).get(), expectedNewHabitsData);
          expect(
            await newDb.select(newDb.habitRecords).get(),
            expectedNewHabitRecordsData,
          );
          expect(await newDb.select(newDb.syncOutbox).get(), isEmpty);
        },
      );
    },
  );
}
