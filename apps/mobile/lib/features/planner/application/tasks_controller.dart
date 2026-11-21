import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/ids.dart';
import '../../../core/data/persisted_list_controller.dart';
import '../../../core/time/clock.dart';
import '../data/task_repository.dart';
import '../domain/planner_task.dart';

/// Tasks preloaded from the database at startup (overridden in `main`).
final initialTasksProvider = Provider<List<PlannerTask>>((ref) => const []);

/// Single source of truth for tasks on screen, persisted on the device.
class TasksController extends PersistedListController<PlannerTask> {
  TaskRepository get _repo => ref.read(taskRepositoryProvider);

  DateTime get _now => ref.read(clockProvider)().toUtc();

  @override
  List<PlannerTask> build() {
    ref.watch(taskRepositoryProvider);
    return listen();
  }

  @override
  Stream<List<PlannerTask>> watchAll() => _repo.watchAll();

  @override
  Future<List<PlannerTask>> fetchAll() => _repo.fetchAll();

  @override
  List<PlannerTask> initialItems() => ref.read(initialTasksProvider);

  /// Creates a task after validation. Resolves to the new id once stored.
  Future<String> add({
    required String title,
    required DateTime start,
    DateTime? end,
    String? description,
    String? notes,
    TaskPriority priority = TaskPriority.medium,
    TaskCategory category = TaskCategory.personal,
  }) async {
    _ensureValid(title: title, start: start, end: end);
    final now = _now;
    final task = PlannerTask(
      id: newUuid(),
      title: title.trim(),
      start: start,
      end: end,
      description: _clean(description),
      notes: _clean(notes),
      priority: priority,
      category: category,
      createdAt: now,
      updatedAt: now,
    );
    await persist([...state, task], () => _repo.upsert(task));
    return task.id;
  }

  Future<void> update(PlannerTask task) {
    _ensureValid(title: task.title, start: task.start, end: task.end);
    final updated = task.copyWith(
      title: task.title.trim(),
      description: () => _clean(task.description),
      notes: () => _clean(task.notes),
      updatedAt: _now,
    );
    return persist(_replace(updated), () => _repo.upsert(updated));
  }

  Future<void> setCompleted(String id, bool completed) {
    final task = byId(id);
    if (task == null || task.completed == completed) return Future.value();
    final now = _now;
    final updated = task.copyWith(
      completed: completed,
      completedAt: () => completed ? now : null,
      updatedAt: now,
    );
    return persist(_replace(updated), () => _repo.upsert(updated));
  }

  Future<void> delete(String id) =>
      persist([...state.where((t) => t.id != id)], () => _repo.delete(id));

  /// Restores a previously deleted task exactly as it was (Undo).
  Future<void> restore(PlannerTask task) =>
      persist([...state.where((t) => t.id != task.id), task], () => _repo.upsert(task));

  PlannerTask? byId(String id) {
    for (final t in state) {
      if (t.id == id) return t;
    }
    return null;
  }

  List<PlannerTask> _replace(PlannerTask task) => [
    for (final t in state) t.id == task.id ? task : t,
  ];

  static String? _clean(String? value) {
    final v = value?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  static void _ensureValid({required String title, required DateTime start, DateTime? end}) {
    final errors = validateTask(title: title, start: start, end: end);
    if (errors.isNotEmpty) throw ArgumentError(errors.map((e) => e.name).join(','));
  }
}

final tasksProvider = NotifierProvider<TasksController, List<PlannerTask>>(TasksController.new);

/// Tasks on [day] (date-only), chronological.
final tasksForDayProvider = Provider.family<List<PlannerTask>, DateTime>((ref, day) {
  final tasks = ref.watch(tasksProvider).where((t) => LocalDates.isSameDay(t.start, day)).toList()
    ..sort(compareTasksChronologically);
  return tasks;
});

final taskByIdProvider = Provider.family<PlannerTask?, String>((ref, id) {
  for (final t in ref.watch(tasksProvider)) {
    if (t.id == id) return t;
  }
  return null;
});
