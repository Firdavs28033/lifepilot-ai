import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

// Local, offline-first schema. Documented in docs/DATABASE_SCHEMA.md (section A).
// Any change here needs: schemaVersion + 1, a step in `_upgrade`, a new schema
// snapshot (`dart run drift_dev make-migrations`) and a migration test.
//
// Constraints are written as explicit SQL CHECKs so the stored rules read exactly
// like the schema documentation.

@DataClassName('TaskRow')
@TableIndex(name: 'ix_tasks_date_start', columns: {#scheduledDate, #startMinute})
@TableIndex(name: 'ix_tasks_status', columns: {#status})
class Tasks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get scheduledDate => text()();
  IntColumn get startMinute => integer()();
  IntColumn get endMinute => integer().nullable()();
  TextColumn get priority => text()();
  TextColumn get category => text()();
  TextColumn get status => text()();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (length(trim(title)) BETWEEN 1 AND 120)',
    'CHECK (description IS NULL OR length(description) <= 1000)',
    'CHECK (notes IS NULL OR length(notes) <= 1000)',
    'CHECK (length(scheduled_date) = 10)',
    'CHECK (start_minute BETWEEN 0 AND 1439)',
    'CHECK (end_minute IS NULL OR (end_minute > start_minute AND end_minute <= 1439))',
    "CHECK (priority IN ('low', 'medium', 'high'))",
    "CHECK (category IN ('work', 'personal', 'health', 'learning', 'home', 'other'))",
    "CHECK (status IN ('open', 'completed'))",
    "CHECK ((status = 'completed') = (completed_at IS NOT NULL))",
  ];
}

@DataClassName('GoalRow')
@TableIndex(name: 'ix_goals_status', columns: {#status})
class Goals extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  TextColumn get category => text()();
  TextColumn get targetDate => text().nullable()();
  TextColumn get status => text()();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (length(trim(title)) BETWEEN 1 AND 120)',
    'CHECK (description IS NULL OR length(description) <= 1000)',
    "CHECK (category IN ('career', 'education', 'health', 'finance', 'relationships', "
        "'personal_growth', 'other'))",
    'CHECK (target_date IS NULL OR length(target_date) = 10)',
    "CHECK (status IN ('active', 'completed'))",
    "CHECK ((status = 'completed') = (completed_at IS NOT NULL))",
  ];
}

@DataClassName('MilestoneRow')
class GoalMilestones extends Table {
  TextColumn get id => text()();
  TextColumn get goalId => text().references(Goals, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  BoolColumn get isDone => boolean().withDefault(const Constant(false))();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get sortOrder => integer()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {goalId, sortOrder},
  ];

  @override
  List<String> get customConstraints => [
    'CHECK (length(trim(title)) BETWEEN 1 AND 120)',
    'CHECK (sort_order >= 0)',
    'CHECK (is_done = (completed_at IS NOT NULL))',
  ];
}

@DataClassName('HabitRow')
class Habits extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();

  /// Bit 0 = Monday … bit 6 = Sunday.
  IntColumn get scheduleMask => integer()();
  TextColumn get startDate => text()();
  TextColumn get status => text().withDefault(const Constant('active'))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (length(trim(title)) BETWEEN 1 AND 80)',
    'CHECK (description IS NULL OR length(description) <= 500)',
    'CHECK (schedule_mask BETWEEN 1 AND 127)',
    'CHECK (length(start_date) = 10)',
    "CHECK (status IN ('active', 'archived'))",
  ];
}

@DataClassName('HabitRecordRow')
class HabitRecords extends Table {
  TextColumn get id => text()();
  TextColumn get habitId => text().references(Habits, #id, onDelete: KeyAction.cascade)();
  TextColumn get recordDate => text()();
  TextColumn get status => text()();
  IntColumn get recordedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {habitId, recordDate},
  ];

  @override
  List<String> get customConstraints => [
    'CHECK (length(record_date) = 10)',
    "CHECK (status IN ('done', 'missed'))",
  ];
}

@DriftDatabase(tables: [Tasks, Goals, GoalMilestones, Habits, HabitRecords])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the on-device database file `<name>.sqlite` in the app's private
  /// application-support directory. `lifepilot` is the original (guest) workspace;
  /// other names are workspaces from `WorkspaceRegistry`.
  factory AppDatabase.open({String name = 'lifepilot'}) => AppDatabase(
    driftDatabase(
      name: name,
      native: const DriftNativeOptions(databaseDirectory: getApplicationSupportDirectory),
    ),
  );

  static const currentSchemaVersion = 1;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: _upgrade,
    beforeOpen: (details) async {
      // Child rows rely on cascades and referential integrity on every connection.
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Step-by-step, additive migrations. Never drops user data.
  Future<void> _upgrade(Migrator m, int from, int to) async {
    if (from > to) {
      // A database written by a newer app version: refuse instead of rebuilding.
      throw UnsupportedDatabaseVersion(found: from, supported: to);
    }
    for (var version = from; version < to; version++) {
      await _migrateFrom(m, version);
    }
  }

  /// One schema step: `version → version + 1`.
  Future<void> _migrateFrom(Migrator m, int version) async {
    switch (version) {
      // case 1: await m.addColumn(...); // the 1 → 2 step goes here
      default:
        throw StateError('No migration defined from schema version $version');
    }
  }
}

/// Thrown when the stored database is newer than this app understands.
class UnsupportedDatabaseVersion implements Exception {
  const UnsupportedDatabaseVersion({required this.found, required this.supported});

  final int found;
  final int supported;

  @override
  String toString() => 'UnsupportedDatabaseVersion(found: $found, supported: $supported)';
}

/// Must be overridden at startup (see `main.dart`) or in tests.
final appDatabaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('appDatabaseProvider must be overridden'),
);
