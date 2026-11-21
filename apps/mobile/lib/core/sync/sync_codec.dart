import 'package:drift/drift.dart';

import '../data/app_database.dart';

/// Entity types of sync protocol v1 (docs/SYNC_PROTOCOL.md §4).
abstract final class SyncEntity {
  static const task = 'task';
  static const goal = 'goal';
  static const milestone = 'milestone';
  static const habit = 'habit';
  static const habitRecord = 'habit_record';

  /// Parents before children: the order pulled pages and imports are written in.
  static const all = [task, goal, milestone, habit, habitRecord];
}

/// Converts local rows to protocol snapshots and back. Dates stay floating `YYYY-MM-DD`;
/// instants are ISO-8601 UTC strings on the wire and epoch milliseconds locally.
abstract final class SyncCodec {
  static String? _instant(int? millis) => millis == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toIso8601String();

  static int? _millis(Object? iso) =>
      iso is String ? DateTime.parse(iso).toUtc().millisecondsSinceEpoch : null;

  static int _millisOrNow(Object? iso) =>
      _millis(iso) ?? DateTime.now().toUtc().millisecondsSinceEpoch;

  /// Snapshot of the row (null if it does not exist) plus its known server version.
  static Future<({Map<String, Object?>? data, int version})> read(
    AppDatabase db,
    String type,
    String id,
  ) async {
    switch (type) {
      case SyncEntity.task:
        final r = await (db.select(db.tasks)..where((t) => t.id.equals(id))).getSingleOrNull();
        return (data: r == null ? null : task(r), version: r?.serverVersion ?? 0);
      case SyncEntity.goal:
        final r = await (db.select(db.goals)..where((t) => t.id.equals(id))).getSingleOrNull();
        return (data: r == null ? null : goal(r), version: r?.serverVersion ?? 0);
      case SyncEntity.milestone:
        final r = await (db.select(
          db.goalMilestones,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return (data: r == null ? null : milestone(r), version: r?.serverVersion ?? 0);
      case SyncEntity.habit:
        final r = await (db.select(db.habits)..where((t) => t.id.equals(id))).getSingleOrNull();
        return (data: r == null ? null : habit(r), version: r?.serverVersion ?? 0);
      case SyncEntity.habitRecord:
        final r = await (db.select(
          db.habitRecords,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return (data: r == null ? null : habitRecord(r), version: r?.serverVersion ?? 0);
    }
    throw ArgumentError.value(type, 'type');
  }

  static Map<String, Object?> task(TaskRow r) => {
    'title': r.title,
    'description': r.description,
    'notes': r.notes,
    'scheduled_date': r.scheduledDate,
    'start_minute': r.startMinute,
    'end_minute': r.endMinute,
    'priority': r.priority,
    'category': r.category,
    'status': r.status,
    'completed_at': _instant(r.completedAt),
    'created_at': _instant(r.createdAt),
    'updated_at': _instant(r.updatedAt),
  };

  static Map<String, Object?> goal(GoalRow r) => {
    'title': r.title,
    'description': r.description,
    'category': r.category,
    'target_date': r.targetDate,
    'status': r.status,
    'completed_at': _instant(r.completedAt),
    'created_at': _instant(r.createdAt),
    'updated_at': _instant(r.updatedAt),
  };

  static Map<String, Object?> milestone(MilestoneRow r) => {
    'goal_id': r.goalId,
    'title': r.title,
    'is_done': r.isDone,
    'completed_at': _instant(r.completedAt),
    'sort_order': r.sortOrder,
    'created_at': _instant(r.createdAt),
    'updated_at': _instant(r.updatedAt),
  };

  static Map<String, Object?> habit(HabitRow r) => {
    'title': r.title,
    'description': r.description,
    'schedule_mask': r.scheduleMask,
    'start_date': r.startDate,
    'status': r.status,
    'created_at': _instant(r.createdAt),
    'updated_at': _instant(r.updatedAt),
  };

  static Map<String, Object?> habitRecord(HabitRecordRow r) => {
    'habit_id': r.habitId,
    'record_date': r.recordDate,
    'status': r.status,
    'recorded_at': _instant(r.recordedAt),
  };

  /// Writes a server snapshot locally with its version. Returns false (and writes
  /// nothing) when a child's parent does not exist on this device.
  static Future<bool> write(
    AppDatabase db,
    String type,
    String id,
    Map<String, Object?> d,
    int version,
  ) async {
    switch (type) {
      case SyncEntity.task:
        await db
            .into(db.tasks)
            .insertOnConflictUpdate(
              TasksCompanion.insert(
                id: id,
                title: d['title']! as String,
                description: Value(d['description'] as String?),
                notes: Value(d['notes'] as String?),
                scheduledDate: d['scheduled_date']! as String,
                startMinute: d['start_minute']! as int,
                endMinute: Value(d['end_minute'] as int?),
                priority: d['priority']! as String,
                category: d['category']! as String,
                status: d['status']! as String,
                completedAt: Value(_millis(d['completed_at'])),
                createdAt: _millisOrNow(d['created_at']),
                updatedAt: _millisOrNow(d['updated_at']),
                serverVersion: Value(version),
              ),
            );
      case SyncEntity.goal:
        await db
            .into(db.goals)
            .insertOnConflictUpdate(
              GoalsCompanion.insert(
                id: id,
                title: d['title']! as String,
                description: Value(d['description'] as String?),
                category: d['category']! as String,
                targetDate: Value(d['target_date'] as String?),
                status: d['status']! as String,
                completedAt: Value(_millis(d['completed_at'])),
                createdAt: _millisOrNow(d['created_at']),
                updatedAt: _millisOrNow(d['updated_at']),
                serverVersion: Value(version),
              ),
            );
      case SyncEntity.milestone:
        final goalId = d['goal_id']! as String;
        if (!await _exists(db, db.goals, db.goals.id, goalId)) return false;
        await db
            .into(db.goalMilestones)
            .insertOnConflictUpdate(
              GoalMilestonesCompanion.insert(
                id: id,
                goalId: goalId,
                title: d['title']! as String,
                isDone: Value(d['is_done']! as bool),
                completedAt: Value(_millis(d['completed_at'])),
                sortOrder: d['sort_order']! as int,
                createdAt: _millisOrNow(d['created_at']),
                updatedAt: _millisOrNow(d['updated_at']),
                serverVersion: Value(version),
              ),
            );
      case SyncEntity.habit:
        await db
            .into(db.habits)
            .insertOnConflictUpdate(
              HabitsCompanion.insert(
                id: id,
                title: d['title']! as String,
                description: Value(d['description'] as String?),
                scheduleMask: d['schedule_mask']! as int,
                startDate: d['start_date']! as String,
                status: Value(d['status']! as String),
                createdAt: _millisOrNow(d['created_at']),
                updatedAt: _millisOrNow(d['updated_at']),
                serverVersion: Value(version),
              ),
            );
      case SyncEntity.habitRecord:
        final habitId = d['habit_id']! as String;
        if (!await _exists(db, db.habits, db.habits.id, habitId)) return false;
        await db
            .into(db.habitRecords)
            .insertOnConflictUpdate(
              HabitRecordsCompanion.insert(
                id: id,
                habitId: habitId,
                recordDate: d['record_date']! as String,
                status: d['status']! as String,
                recordedAt: _millisOrNow(d['recorded_at']),
                serverVersion: Value(version),
              ),
            );
      default:
        throw ArgumentError.value(type, 'type');
    }
    return true;
  }

  /// Deletes the local row (children follow through `ON DELETE CASCADE`).
  static Future<void> delete(AppDatabase db, String type, String id) async {
    final table = _table(db, type);
    await db.customUpdate(
      'DELETE FROM ${table.actualTableName} WHERE id = ?',
      variables: [Variable.withString(id)],
      // Cascaded children are notified too, so open screens refresh.
      updates: {
        table,
        if (type == SyncEntity.goal) db.goalMilestones,
        if (type == SyncEntity.habit) db.habitRecords,
      },
      updateKind: UpdateKind.delete,
    );
  }

  /// Sets the known server version without touching the data.
  static Future<void> setVersion(AppDatabase db, String type, String id, int version) =>
      db.customUpdate(
        'UPDATE ${_table(db, type).actualTableName} SET server_version = ? WHERE id = ?',
        variables: [Variable.withInt(version), Variable.withString(id)],
        updates: {_table(db, type)},
      );

  static TableInfo<Table, Object?> _table(AppDatabase db, String type) => switch (type) {
    SyncEntity.task => db.tasks,
    SyncEntity.goal => db.goals,
    SyncEntity.milestone => db.goalMilestones,
    SyncEntity.habit => db.habits,
    SyncEntity.habitRecord => db.habitRecords,
    _ => throw ArgumentError.value(type, 'type'),
  };

  static Future<bool> _exists(
    AppDatabase db,
    TableInfo<Table, Object?> table,
    GeneratedColumn<String> idColumn,
    String id,
  ) async {
    final row =
        await (db.selectOnly(table)
              ..addColumns([idColumn])
              ..where(idColumn.equals(id)))
            .getSingleOrNull();
    return row != null;
  }

  /// Ids of every row of [type] (local), with their server versions.
  static Future<Map<String, int>> versions(AppDatabase db, String type) async {
    final table = _table(db, type);
    final rows = await db
        .customSelect('SELECT id, server_version FROM ${table.actualTableName}', readsFrom: {table})
        .get();
    return {for (final r in rows) r.read<String>('id'): r.read<int>('server_version')};
  }
}
