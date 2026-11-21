import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/ids.dart';
import '../../../core/data/persisted_list_controller.dart';
import '../../../core/time/clock.dart';
import '../data/goal_repository.dart';
import '../domain/goal.dart';

/// Goals preloaded from the database at startup (overridden in `main`).
final initialGoalsProvider = Provider<List<Goal>>((ref) => const []);

class GoalsController extends PersistedListController<Goal> {
  GoalRepository get _repo => ref.read(goalRepositoryProvider);

  DateTime get _now => ref.read(clockProvider)().toUtc();

  @override
  List<Goal> build() {
    ref.watch(goalRepositoryProvider);
    return listen();
  }

  @override
  Stream<List<Goal>> watchAll() => _repo.watchAll();

  @override
  Future<List<Goal>> fetchAll() => _repo.fetchAll();

  @override
  List<Goal> initialItems() => ref.read(initialGoalsProvider);

  Future<String> add({
    required String title,
    required GoalCategory category,
    String? description,
    DateTime? targetDate,
    List<String> milestoneTitles = const [],
  }) async {
    _ensureValid(title, targetDate);
    final now = _now;
    final titles = milestoneTitles.map((t) => t.trim()).where((t) => t.isNotEmpty);
    final goal = Goal(
      id: newUuid(),
      title: title.trim(),
      category: category,
      description: _clean(description),
      targetDate: targetDate == null ? null : LocalDates.dateOnly(targetDate),
      milestones: [
        for (final (i, t) in titles.take(Goal.maxMilestones).indexed)
          Milestone(id: newUuid(), title: t, sortOrder: i, createdAt: now, updatedAt: now),
      ],
      createdAt: now,
      updatedAt: now,
    );
    await _save(goal, [...state, goal]);
    return goal.id;
  }

  Future<void> update(Goal goal) {
    _ensureValid(goal.title, goal.targetDate, allowPastTarget: true);
    return _saveEdited(
      goal.copyWith(title: goal.title.trim(), description: () => _clean(goal.description)),
    );
  }

  Future<void> delete(String id) =>
      persist([...state.where((g) => g.id != id)], () => _repo.delete(id));

  Future<void> setCompleted(String id, bool completed) => _edit(
    id,
    (g) => g.completed == completed
        ? g
        : g.copyWith(completed: completed, completedAt: () => completed ? _now : null),
  );

  Future<void> toggleMilestone(String goalId, String milestoneId) => _edit(
    goalId,
    (g) => g.copyWith(
      milestones: [
        for (final m in g.milestones)
          m.id == milestoneId
              ? m.copyWith(done: !m.done, completedAt: () => m.done ? null : _now, updatedAt: _now)
              : m,
      ],
    ),
  );

  Future<void> addMilestone(String goalId, String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return Future.value();
    return _edit(goalId, (g) {
      if (g.milestones.length >= Goal.maxMilestones) return g;
      final next = g.milestones.fold(-1, (max, m) => m.sortOrder > max ? m.sortOrder : max) + 1;
      final now = _now;
      return g.copyWith(
        milestones: [
          ...g.milestones,
          Milestone(id: newUuid(), title: trimmed, sortOrder: next, createdAt: now, updatedAt: now),
        ],
      );
    });
  }

  Future<void> renameMilestone(String goalId, String milestoneId, String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty || trimmed.length > Goal.maxTitleLength) return Future.value();
    return _edit(
      goalId,
      (g) => g.copyWith(
        milestones: [
          for (final m in g.milestones)
            m.id == milestoneId ? m.copyWith(title: trimmed, updatedAt: _now) : m,
        ],
      ),
    );
  }

  Future<void> removeMilestone(String goalId, String milestoneId) => _edit(
    goalId,
    (g) => g.copyWith(milestones: [...g.milestones.where((m) => m.id != milestoneId)]),
  );

  Future<void> _edit(String id, Goal Function(Goal) change) {
    for (final g in state) {
      if (g.id != id) continue;
      final changed = change(g);
      if (identical(changed, g)) return Future.value();
      return _saveEdited(changed);
    }
    return Future.value();
  }

  Future<void> _saveEdited(Goal goal) {
    final stamped = goal.copyWith(updatedAt: _now);
    return _save(stamped, [for (final g in state) g.id == stamped.id ? stamped : g]);
  }

  Future<void> _save(Goal goal, List<Goal> optimistic) =>
      persist(optimistic, () => _repo.upsert(goal));

  void _ensureValid(String title, DateTime? target, {bool allowPastTarget = false}) {
    final today = LocalDates.dateOnly(ref.read(clockProvider)());
    final errors = validateGoal(title: title, today: today, targetDate: target)
      ..removeWhere((e) => allowPastTarget && e == GoalFieldError.targetDateInPast);
    if (errors.isNotEmpty) throw ArgumentError(errors.map((e) => e.name).join(','));
  }

  static String? _clean(String? value) {
    final v = value?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }
}

final goalsProvider = NotifierProvider<GoalsController, List<Goal>>(GoalsController.new);

final goalByIdProvider = Provider.family<Goal?, String>((ref, id) {
  for (final g in ref.watch(goalsProvider)) {
    if (g.id == id) return g;
  }
  return null;
});
