import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/app_database.dart';
import '../../../core/data/db_codec.dart';
import '../../../core/sync/sync_codec.dart';
import '../../../core/sync/sync_store.dart';
import '../domain/planner_task.dart';

/// Task storage contract. Implemented by [DriftTaskRepository] (on-device SQLite).
/// A synchronising implementation can replace it later without touching the UI.
abstract interface class TaskRepository {
  /// All tasks, chronological; emits again after every change.
  Stream<List<PlannerTask>> watchAll();

  Future<List<PlannerTask>> fetchAll();

  /// Tasks scheduled on the local calendar [day].
  Future<List<PlannerTask>> fetchByDate(DateTime day);

  /// Tasks with `from <= date < toExclusive` (e.g. a week).
  Future<List<PlannerTask>> fetchRange(DateTime from, DateTime toExclusive);

  /// Open tasks starting at or after [now], soonest first.
  Future<List<PlannerTask>> fetchUpcoming(DateTime now, {int limit = 20});

  /// Inserts or replaces the task (one transaction).
  Future<void> upsert(PlannerTask task);

  Future<void> delete(String id);
}

class DriftTaskRepository implements TaskRepository {
  DriftTaskRepository(this._db) : _sync = SyncStore(_db);

  final AppDatabase _db;

  /// Outbox writes share the repository transaction (atomic change + operation).
  final SyncStore _sync;

  SimpleSelectStatement<$TasksTable, TaskRow> _ordered() => _db.select(_db.tasks)
    ..orderBy([
      (t) => OrderingTerm.asc(t.scheduledDate),
      (t) => OrderingTerm.asc(t.startMinute),
      (t) => OrderingTerm.asc(t.createdAt),
    ]);

  @override
  Stream<List<PlannerTask>> watchAll() => _ordered().watch().map(_toDomainList);

  @override
  Future<List<PlannerTask>> fetchAll() => _ordered().get().then(_toDomainList);

  @override
  Future<List<PlannerTask>> fetchByDate(DateTime day) {
    final q = _ordered()..where((t) => t.scheduledDate.equals(DbCodec.date(day)));
    return q.get().then(_toDomainList);
  }

  @override
  Future<List<PlannerTask>> fetchRange(DateTime from, DateTime toExclusive) {
    final q = _ordered()
      ..where(
        (t) =>
            t.scheduledDate.isBiggerOrEqualValue(DbCodec.date(from)) &
            t.scheduledDate.isSmallerThanValue(DbCodec.date(toExclusive)),
      );
    return q.get().then(_toDomainList);
  }

  @override
  Future<List<PlannerTask>> fetchUpcoming(DateTime now, {int limit = 20}) {
    final today = DbCodec.date(now);
    final minute = DbCodec.minuteOfDay(now);
    final q = _ordered()
      ..where(
        (t) =>
            t.status.equals('open') &
            (t.scheduledDate.isBiggerThanValue(today) |
                (t.scheduledDate.equals(today) & t.startMinute.isBiggerOrEqualValue(minute))),
      )
      ..limit(limit);
    return q.get().then(_toDomainList);
  }

  @override
  Future<void> upsert(PlannerTask task) => _db.transaction(() async {
    final before = (await SyncCodec.read(_db, SyncEntity.task, task.id)).data;
    await _db.into(_db.tasks).insertOnConflictUpdate(_toCompanion(task));
    await _sync.recordUpsertIfChanged(SyncEntity.task, task.id, before);
  });

  @override
  Future<void> delete(String id) => _db.transaction(() async {
    final known = await SyncCodec.read(_db, SyncEntity.task, id);
    if (known.data != null) await _sync.recordDelete(SyncEntity.task, id, known.version);
    await (_db.delete(_db.tasks)..where((t) => t.id.equals(id))).go();
  });

  static List<PlannerTask> _toDomainList(List<TaskRow> rows) => [
    for (final r in rows) _toDomain(r),
  ];

  static PlannerTask _toDomain(TaskRow r) => PlannerTask(
    id: r.id,
    title: r.title,
    description: r.description,
    notes: r.notes,
    start: DbCodec.atMinute(r.scheduledDate, r.startMinute),
    end: r.endMinute == null ? null : DbCodec.atMinute(r.scheduledDate, r.endMinute!),
    priority: TaskPriority.values.byName(r.priority),
    category: TaskCategory.values.byName(r.category),
    completed: r.status == 'completed',
    completedAt: r.completedAt == null ? null : DbCodec.parseInstant(r.completedAt!),
    createdAt: DbCodec.parseInstant(r.createdAt),
    updatedAt: DbCodec.parseInstant(r.updatedAt),
  );

  static TasksCompanion _toCompanion(PlannerTask t) {
    final now = DateTime.now();
    return TasksCompanion.insert(
      id: t.id,
      title: t.title,
      description: Value(t.description),
      notes: Value(t.notes),
      scheduledDate: DbCodec.date(t.start),
      startMinute: DbCodec.minuteOfDay(t.start),
      endMinute: Value(t.end == null ? null : DbCodec.minuteOfDay(t.end!)),
      priority: t.priority.name,
      category: t.category.name,
      status: t.completed ? 'completed' : 'open',
      completedAt: Value(t.completed ? DbCodec.instant(t.completedAt ?? t.updatedAt ?? now) : null),
      createdAt: DbCodec.instant(t.createdAt ?? now),
      updatedAt: DbCodec.instant(t.updatedAt ?? now),
    );
  }
}

final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => DriftTaskRepository(ref.watch(appDatabaseProvider)),
);
