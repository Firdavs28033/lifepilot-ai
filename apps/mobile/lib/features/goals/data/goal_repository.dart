import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/app_database.dart';
import '../../../core/data/db_codec.dart';
import '../../../core/sync/sync_codec.dart';
import '../../../core/sync/sync_store.dart';
import '../domain/goal.dart';

/// Goal storage contract (a goal is stored together with its milestones).
abstract interface class GoalRepository {
  /// All goals with their milestones (by sort order); emits after every change
  /// to either table.
  Stream<List<Goal>> watchAll();

  Future<List<Goal>> fetchAll();

  /// Writes the goal and makes its stored milestones match [Goal.milestones]
  /// exactly, in one transaction.
  Future<void> upsert(Goal goal);

  /// Deletes the goal; its milestones are removed by `ON DELETE CASCADE`.
  Future<void> delete(String id);
}

class DriftGoalRepository implements GoalRepository {
  DriftGoalRepository(this._db) : _sync = SyncStore(_db);

  final AppDatabase _db;
  final SyncStore _sync;

  JoinedSelectStatement<HasResultSet, dynamic> _joined() =>
      _db.select(_db.goals).join([
        leftOuterJoin(_db.goalMilestones, _db.goalMilestones.goalId.equalsExp(_db.goals.id)),
      ])..orderBy([
        OrderingTerm.asc(_db.goals.createdAt),
        OrderingTerm.asc(_db.goalMilestones.sortOrder),
        // Sort order may repeat after concurrent edits on two devices (schema v2).
        OrderingTerm.asc(_db.goalMilestones.id),
      ]);

  @override
  Stream<List<Goal>> watchAll() => _joined().watch().map(_group);

  @override
  Future<List<Goal>> fetchAll() => _joined().get().then(_group);

  @override
  Future<void> upsert(Goal goal) => _db.transaction(() async {
    final now = DateTime.now();
    final goalBefore = (await SyncCodec.read(_db, SyncEntity.goal, goal.id)).data;
    final stored = await (_db.select(
      _db.goalMilestones,
    )..where((m) => m.goalId.equals(goal.id))).get();
    final milestonesBefore = {for (final m in stored) m.id: SyncCodec.milestone(m)};

    await _db.into(_db.goals).insertOnConflictUpdate(_goalCompanion(goal, now));
    await _sync.recordUpsertIfChanged(SyncEntity.goal, goal.id, goalBefore);
    final keep = {for (final m in goal.milestones) m.id};
    for (final m in stored.where((m) => !keep.contains(m.id))) {
      await _sync.recordDelete(SyncEntity.milestone, m.id, m.serverVersion);
    }
    await (_db.delete(
      _db.goalMilestones,
    )..where((m) => m.goalId.equals(goal.id) & m.id.isNotIn(keep))).go();
    for (final m in goal.milestones) {
      await _db
          .into(_db.goalMilestones)
          .insertOnConflictUpdate(_milestoneCompanion(goal.id, m, now));
      await _sync.recordUpsertIfChanged(SyncEntity.milestone, m.id, milestonesBefore[m.id]);
    }
  });

  @override
  Future<void> delete(String id) => _db.transaction(() async {
    final known = await SyncCodec.read(_db, SyncEntity.goal, id);
    final children = await (_db.select(
      _db.goalMilestones,
    )..where((m) => m.goalId.equals(id))).get();
    // The server tombstones synced milestones with the goal; unsent ones are dropped.
    await _sync.dropChildren(SyncEntity.milestone, [for (final m in children) m.id]);
    if (known.data != null) await _sync.recordDelete(SyncEntity.goal, id, known.version);
    await (_db.delete(_db.goals)..where((g) => g.id.equals(id))).go();
  });

  List<Goal> _group(List<TypedResult> rows) {
    final order = <String>[];
    final goals = <String, GoalRow>{};
    final milestones = <String, List<Milestone>>{};
    for (final row in rows) {
      final g = row.readTable(_db.goals);
      if (!goals.containsKey(g.id)) {
        goals[g.id] = g;
        order.add(g.id);
        milestones[g.id] = [];
      }
      final m = row.readTableOrNull(_db.goalMilestones);
      if (m != null) milestones[g.id]!.add(_milestone(m));
    }
    return [for (final id in order) _goal(goals[id]!, milestones[id]!)];
  }

  static Goal _goal(GoalRow r, List<Milestone> milestones) => Goal(
    id: r.id,
    title: r.title,
    description: r.description,
    category: _categoryFromDb(r.category),
    targetDate: r.targetDate == null ? null : DbCodec.parseDate(r.targetDate!),
    milestones: List.unmodifiable(milestones),
    completed: r.status == 'completed',
    completedAt: r.completedAt == null ? null : DbCodec.parseInstant(r.completedAt!),
    createdAt: DbCodec.parseInstant(r.createdAt),
    updatedAt: DbCodec.parseInstant(r.updatedAt),
  );

  static Milestone _milestone(MilestoneRow r) => Milestone(
    id: r.id,
    title: r.title,
    done: r.isDone,
    completedAt: r.completedAt == null ? null : DbCodec.parseInstant(r.completedAt!),
    sortOrder: r.sortOrder,
    createdAt: DbCodec.parseInstant(r.createdAt),
    updatedAt: DbCodec.parseInstant(r.updatedAt),
  );

  static GoalsCompanion _goalCompanion(Goal g, DateTime now) => GoalsCompanion.insert(
    id: g.id,
    title: g.title,
    description: Value(g.description),
    category: _categoryToDb(g.category),
    targetDate: Value(g.targetDate == null ? null : DbCodec.date(g.targetDate!)),
    status: g.completed ? 'completed' : 'active',
    completedAt: Value(g.completed ? DbCodec.instant(g.completedAt ?? g.updatedAt ?? now) : null),
    createdAt: DbCodec.instant(g.createdAt ?? now),
    updatedAt: DbCodec.instant(g.updatedAt ?? now),
  );

  static GoalMilestonesCompanion _milestoneCompanion(String goalId, Milestone m, DateTime now) =>
      GoalMilestonesCompanion.insert(
        id: m.id,
        goalId: goalId,
        title: m.title,
        isDone: Value(m.done),
        completedAt: Value(m.done ? DbCodec.instant(m.completedAt ?? m.updatedAt ?? now) : null),
        sortOrder: m.sortOrder,
        createdAt: DbCodec.instant(m.createdAt ?? now),
        updatedAt: DbCodec.instant(m.updatedAt ?? now),
      );

  // Stored as snake_case to keep the schema language-neutral.
  static String _categoryToDb(GoalCategory c) =>
      c == GoalCategory.personalGrowth ? 'personal_growth' : c.name;

  static GoalCategory _categoryFromDb(String v) =>
      v == 'personal_growth' ? GoalCategory.personalGrowth : GoalCategory.values.byName(v);
}

final goalRepositoryProvider = Provider<GoalRepository>(
  (ref) => DriftGoalRepository(ref.watch(appDatabaseProvider)),
);
