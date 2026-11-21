import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'ids.dart';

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

  /// Last server revision this device knows for the row (0 = never synced). Phase 05.
  IntColumn get serverVersion => integer().withDefault(const Constant(0))();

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

  /// Last server revision this device knows for the row (0 = never synced). Phase 05.
  IntColumn get serverVersion => integer().withDefault(const Constant(0))();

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

  /// Last server revision this device knows for the row (0 = never synced). Phase 05.
  IntColumn get serverVersion => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};

  // Schema v2: (goal_id, sort_order) is no longer unique. Two devices may add milestones
  // concurrently; display order is (sort_order, id). See docs/CONFLICT_RESOLUTION.md §3.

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

  /// Last server revision this device knows for the row (0 = never synced). Phase 05.
  IntColumn get serverVersion => integer().withDefault(const Constant(0))();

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

  /// Last server revision this device knows for the row (0 = never synced). Phase 05.
  IntColumn get serverVersion => integer().withDefault(const Constant(0))();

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

// ---- Synchronization bookkeeping (schema v2, Phase 05; docs/SYNC_ARCHITECTURE.md) ---------

/// Durable outbox: one row per local change waiting for the server.
@DataClassName('OutboxRow')
@TableIndex(name: 'ix_sync_outbox_entity', columns: {#entityType, #entityId})
class SyncOutbox extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get operationId => text().unique()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get opType => text()();

  /// Full entity snapshot (JSON) for upserts; null for deletes.
  TextColumn get payload => text().nullable()();
  IntColumn get baseVersion => integer()();
  IntColumn get createdAt => integer()();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  IntColumn get nextRetryAt => integer().withDefault(const Constant(0))();

  /// pending · conflict (needs the user) · failed (rejected or retries exhausted).
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get lastError => text().nullable()();

  @override
  List<String> get customConstraints => [
    "CHECK (op_type IN ('upsert', 'delete'))",
    "CHECK (status IN ('pending', 'conflict', 'failed'))",
    "CHECK (entity_type IN ('task', 'goal', 'milestone', 'habit', 'habit_record'))",
  ];
}

/// Workspace-level sync state (owner, cursor, last successful sync).
@DataClassName('SyncMetaRow')
class SyncMeta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Operations the server did not accept, kept until the user decides.
@DataClassName('SyncConflictRow')
class SyncConflicts extends Table {
  TextColumn get operationId => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();

  /// conflict · rejected · failed
  TextColumn get kind => text()();
  TextColumn get reason => text()();
  TextColumn get localPayload => text().nullable()();
  TextColumn get serverPayload => text().nullable()();
  IntColumn get serverVersion => integer().nullable()();
  BoolColumn get serverDeleted => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {operationId};
}

/// Server versions of deleted entities, so re-creating the same id later (habit records)
/// is sent with the right base version instead of being refused.
@DataClassName('SyncTombstoneRow')
class SyncTombstones extends Table {
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  IntColumn get version => integer()();

  @override
  Set<Column> get primaryKey => {entityType, entityId};
}

@DriftDatabase(
  tables: [
    Tasks,
    Goals,
    GoalMilestones,
    Habits,
    HabitRecords,
    SyncOutbox,
    SyncMeta,
    SyncConflicts,
    SyncTombstones,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the on-device database file `<name>.sqlite` in the app's private
  /// application-support directory. `lifepilot` is the original (guest) workspace;
  /// other names are workspaces from `WorkspaceRegistry`.
  /// Names may contain one sub-directory (`accounts/…`, excluded from Android backups).
  factory AppDatabase.open({String name = 'lifepilot'}) => AppDatabase(
    driftDatabase(
      name: name,
      native: DriftNativeOptions(
        databasePath: () async {
          final dir = await getApplicationSupportDirectory();
          final file = File('${dir.path}/$name.sqlite');
          await file.parent.create(recursive: true);
          return file.path;
        },
      ),
    ),
  );

  static const currentSchemaVersion = 2;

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
      case 1:
        // Phase 05 (sync). Additive: new columns default to 0 (never synced), new tables
        // start empty; goal_milestones is rebuilt (rows copied) to drop the unique
        // (goal_id, sort_order) key; habit record ids become deterministic per habit/day.
        await m.addColumn(tasks, tasks.serverVersion);
        await m.addColumn(goals, goals.serverVersion);
        await m.addColumn(habits, habits.serverVersion);
        await m.addColumn(habitRecords, habitRecords.serverVersion);
        await m.alterTable(
          TableMigration(goalMilestones, newColumns: [goalMilestones.serverVersion]),
        );
        await m.createTable(syncOutbox);
        await m.createTable(syncMeta);
        await m.createTable(syncConflicts);
        await m.createTable(syncTombstones);
        await m.createIndex(ixSyncOutboxEntity);
        for (final r in await customSelect(
          'SELECT id, habit_id, record_date FROM habit_records',
        ).get()) {
          final oldId = r.read<String>('id');
          final newId = habitRecordId(r.read<String>('habit_id'), r.read<String>('record_date'));
          if (newId != oldId) {
            await customUpdate(
              'UPDATE habit_records SET id = ? WHERE id = ?',
              variables: [Variable.withString(newId), Variable.withString(oldId)],
              updates: {habitRecords},
            );
          }
        }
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
