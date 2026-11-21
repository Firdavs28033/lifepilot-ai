import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/ui.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../application/tasks_controller.dart';
import '../../domain/planner_task.dart';
import '../planner_labels.dart';

/// Task row wired to the controller: toggle completes (with feedback),
/// tap opens the detail screen.
class PlannerTaskTile extends ConsumerWidget {
  const PlannerTaskTile({super.key, required this.task, this.showCategory = true});

  final PlannerTask task;
  final bool showCategory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return LifeTaskTile(
      key: ValueKey('task-${task.id}'),
      accent: switch (task.priority) {
        TaskPriority.high => StatusColors.of(context).danger,
        TaskPriority.medium => StatusColors.of(context).warning,
        TaskPriority.low => null,
      },
      title: task.title,
      subtitle: taskTimeLabel(context, task),
      completed: task.completed,
      toggleSemanticLabel: task.completed
          ? l10n.taskToggleLabelDone(task.title)
          : l10n.taskToggleLabel(task.title),
      badges: [
        LifePriorityBadge(
          priority: toLifePriority(task.priority),
          label: taskPriorityLabel(l10n, task.priority),
        ),
        if (showCategory) LifeBadge(label: taskCategoryLabel(l10n, task.category)),
      ],
      onToggle: (done) {
        ref.read(tasksProvider.notifier).setCompleted(task.id, done);
        if (done) LifeSnackbar.show(context, l10n.taskCompletedSnack);
      },
      onTap: () => context.push(AppRoutes.task(task.id)),
    );
  }
}
