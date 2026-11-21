import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/planner_task.dart';

String taskPriorityLabel(AppLocalizations l10n, TaskPriority p) => switch (p) {
  TaskPriority.low => l10n.priorityLow,
  TaskPriority.medium => l10n.priorityMedium,
  TaskPriority.high => l10n.priorityHigh,
};

LifePriority toLifePriority(TaskPriority p) => switch (p) {
  TaskPriority.low => LifePriority.low,
  TaskPriority.medium => LifePriority.medium,
  TaskPriority.high => LifePriority.high,
};

String taskCategoryLabel(AppLocalizations l10n, TaskCategory c) => switch (c) {
  TaskCategory.work => l10n.categoryWork,
  TaskCategory.personal => l10n.categoryPersonal,
  TaskCategory.health => l10n.categoryHealth,
  TaskCategory.learning => l10n.categoryLearning,
  TaskCategory.home => l10n.categoryHome,
  TaskCategory.other => l10n.categoryOther,
};

IconData taskCategoryIcon(TaskCategory c) => switch (c) {
  TaskCategory.work => Icons.work_outline,
  TaskCategory.personal => Icons.person_outline,
  TaskCategory.health => Icons.favorite_outline,
  TaskCategory.learning => Icons.school_outlined,
  TaskCategory.home => Icons.home_outlined,
  TaskCategory.other => Icons.category_outlined,
};

/// "09:00" or "09:00 – 10:30", using the locale and 12/24-hour preference.
String taskTimeLabel(BuildContext context, PlannerTask task) {
  final start = LifeFormat.time(context, task.start);
  final end = task.end;
  if (end == null) return start;
  return AppLocalizations.of(context).timeRange(start, LifeFormat.time(context, end));
}

String? taskErrorText(AppLocalizations l10n, Set<TaskFieldError> errors) {
  if (errors.contains(TaskFieldError.titleRequired)) return l10n.errorTitleRequired;
  if (errors.contains(TaskFieldError.titleTooLong)) {
    return l10n.errorTitleTooLong(PlannerTask.maxTitleLength.toString());
  }
  return null;
}
