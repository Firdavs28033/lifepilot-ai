import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/data/app_database.dart';
import '../core/data/workspace.dart';
import '../core/sync/sync_store.dart';
import '../features/goals/application/goals_controller.dart';
import '../features/goals/data/goal_repository.dart';
import '../features/goals/domain/goal.dart';
import '../features/habits/application/habits_controller.dart';
import '../features/habits/data/habit_repository.dart';
import '../features/habits/domain/habit.dart';
import '../features/planner/application/tasks_controller.dart';
import '../features/planner/data/task_repository.dart';
import '../features/planner/domain/planner_task.dart';

/// True when stored data could not be read (the shell tells the user).
final startupLoadFailedProvider = Provider<bool>((ref) => false);

/// An open local workspace plus a snapshot of its contents, so the first frame after
/// startup (or after switching accounts) already shows that workspace's data.
@immutable
class WorkspaceSnapshot {
  const WorkspaceSnapshot({
    required this.file,
    required this.db,
    this.tasks = const [],
    this.goals = const [],
    this.habits = const [],
    this.loadFailed = false,
  });

  final String file;
  final AppDatabase db;
  final List<PlannerTask> tasks;
  final List<Goal> goals;
  final List<Habit> habits;
  final bool loadFailed;

  bool get hasData => tasks.isNotEmpty || goals.isNotEmpty || habits.isNotEmpty;
}

/// Reads [db] once. Never deletes, resets or seeds data: if reading fails, the
/// snapshot is empty, [WorkspaceSnapshot.loadFailed] is set and the file is untouched.
Future<WorkspaceSnapshot> loadWorkspace(String file, AppDatabase db) async {
  try {
    return WorkspaceSnapshot(
      file: file,
      db: db,
      tasks: await DriftTaskRepository(db).fetchAll(),
      goals: await DriftGoalRepository(db).fetchAll(),
      habits: await DriftHabitRepository(db).fetchAll(),
    );
  } on Object catch (error) {
    debugPrint('LifePilot local data load failed: ${error.runtimeType}');
    return WorkspaceSnapshot(file: file, db: db, loadFailed: true);
  }
}

final initialWorkspaceProvider = Provider<WorkspaceSnapshot>(
  (ref) => throw UnimplementedError('initialWorkspaceProvider must be overridden'),
);

/// Owns the open workspace. Switching rebuilds every repository and controller
/// (they watch [appDatabaseProvider]), then closes the previous database.
class WorkspaceController extends Notifier<WorkspaceSnapshot> implements WorkspaceSwitcher {
  @override
  WorkspaceSnapshot build() => ref.read(initialWorkspaceProvider);

  @override
  String get activeFile => state.file;

  @override
  bool get activeHasData => state.hasData;

  @override
  Future<void> activate(String file) async {
    if (file == state.file) return;
    final previous = state;
    final db = ref.read(databaseOpenerProvider)(file);
    state = await loadWorkspace(file, db);
    // Let dependents rebuild against the new database before closing the old one.
    await Future<void>.delayed(Duration.zero);
    await previous.db.close();
  }

  @override
  Future<bool> bindOwner(String userId) => SyncStore(state.db).bindOwner(userId);

  @override
  Future<void> deleteFile(String file) async {
    if (file == state.file) throw StateError('cannot delete the open workspace');
    await ref.read(workspaceFileDeleterProvider)(file);
  }
}

final workspaceControllerProvider = NotifierProvider<WorkspaceController, WorkspaceSnapshot>(
  WorkspaceController.new,
);

/// Provider overrides that hand the initial workspace to the app.
List<Override> workspaceOverrides(WorkspaceSnapshot initial) => [
  initialWorkspaceProvider.overrideWithValue(initial),
  appDatabaseProvider.overrideWith((ref) => ref.watch(workspaceControllerProvider).db),
  initialTasksProvider.overrideWith((ref) => ref.watch(workspaceControllerProvider).tasks),
  initialGoalsProvider.overrideWith((ref) => ref.watch(workspaceControllerProvider).goals),
  initialHabitsProvider.overrideWith((ref) => ref.watch(workspaceControllerProvider).habits),
  startupLoadFailedProvider.overrideWith(
    (ref) => ref.watch(workspaceControllerProvider).loadFailed,
  ),
  workspaceSwitcherProvider.overrideWith((ref) => ref.watch(workspaceControllerProvider.notifier)),
];

/// Startup path for a single, already open database (tests and the guest default).
Future<List<Override>> localDataOverrides(
  AppDatabase db, {
  String file = WorkspaceRegistry.defaultGuestFile,
}) async => workspaceOverrides(await loadWorkspace(file, db));
