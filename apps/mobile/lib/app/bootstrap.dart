import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/data/app_database.dart';
import '../features/goals/application/goals_controller.dart';
import '../features/goals/data/goal_repository.dart';
import '../features/habits/application/habits_controller.dart';
import '../features/habits/data/habit_repository.dart';
import '../features/planner/application/tasks_controller.dart';
import '../features/planner/data/task_repository.dart';

/// True when stored data could not be read at startup (the shell tells the user).
final startupLoadFailedProvider = Provider<bool>((ref) => false);

/// Provider overrides that hand [db] and a preloaded snapshot of its contents to
/// the app, so the first frame already shows the user's stored data.
///
/// Never deletes, resets or seeds data. If reading fails, the app starts with
/// empty lists, reports the failure, and leaves the database untouched.
Future<List<Override>> localDataOverrides(AppDatabase db) async {
  final base = [appDatabaseProvider.overrideWithValue(db)];
  try {
    final tasks = await DriftTaskRepository(db).fetchAll();
    final goals = await DriftGoalRepository(db).fetchAll();
    final habits = await DriftHabitRepository(db).fetchAll();
    return [
      ...base,
      initialTasksProvider.overrideWithValue(tasks),
      initialGoalsProvider.overrideWithValue(goals),
      initialHabitsProvider.overrideWithValue(habits),
    ];
  } on Object catch (error) {
    debugPrint('LifePilot local data load failed: ${error.runtimeType}');
    return [...base, startupLoadFailedProvider.overrideWithValue(true)];
  }
}
