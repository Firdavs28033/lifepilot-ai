import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/tasks_controller.dart';
import 'planner_labels.dart';

class TaskDetailScreen extends ConsumerWidget {
  const TaskDetailScreen({super.key, required this.taskId});

  final String taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final task = ref.watch(taskByIdProvider(taskId));
    if (task == null) {
      return Scaffold(
        appBar: AppBar(),
        body: LifeEmptyState(
          icon: Icons.search_off,
          title: l10n.notFoundTitle,
          message: l10n.notFoundMessage,
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final controller = ref.read(tasksProvider.notifier);

    Future<void> delete() async {
      final confirmed = await LifeConfirmationDialog.show(
        context,
        title: l10n.taskDeleteTitle,
        message: l10n.deleteConfirmMessage,
        confirmLabel: l10n.delete,
        cancelLabel: l10n.cancel,
        destructive: true,
      );
      if (!confirmed || !context.mounted) return;
      await controller.delete(task.id);
      if (!context.mounted) return;
      LifeSnackbar.show(
        context,
        l10n.taskDeleted,
        actionLabel: l10n.undo,
        onAction: () => controller.restore(task),
      );
      context.pop();
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.taskDetailTitle),
        actions: [
          IconButton(
            tooltip: l10n.edit,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push(AppRoutes.editTask(task.id)),
          ),
          IconButton(
            tooltip: l10n.delete,
            icon: const Icon(Icons.delete_outline),
            onPressed: delete,
          ),
        ],
      ),
      body: LifeScrollBody(
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              LifeBadge(
                label: task.completed ? l10n.taskStatusDone : l10n.taskStatusOpen,
                tone: task.completed ? LifeTone.success : LifeTone.neutral,
                icon: task.completed ? Icons.check : Icons.radio_button_unchecked,
              ),
              LifePriorityBadge(
                priority: toLifePriority(task.priority),
                label: taskPriorityLabel(l10n, task.priority),
              ),
              LifeBadge(
                label: taskCategoryLabel(l10n, task.category),
                icon: taskCategoryIcon(task.category),
              ),
            ],
          ),
          AppSpacing.gapLg,
          Text(task.title, style: text.headlineSmall),
          AppSpacing.gapLg,
          LifeCard(
            child: Column(
              children: [
                _InfoRow(
                  icon: Icons.event_outlined,
                  label: l10n.taskFieldDate,
                  value: LifeFormat.fullDate(context, task.start),
                ),
                const Divider(height: AppSpacing.xl),
                _InfoRow(
                  icon: Icons.schedule,
                  label: l10n.taskFieldStart,
                  value: taskTimeLabel(context, task),
                ),
              ],
            ),
          ),
          if (task.description != null) ...[
            AppSpacing.gapLg,
            LifeSectionHeader(title: l10n.taskFieldDescription),
            Text(task.description!, style: text.bodyLarge),
          ],
          if (task.notes != null) ...[
            AppSpacing.gapLg,
            LifeSectionHeader(title: l10n.taskFieldNotes),
            Text(task.notes!, style: text.bodyLarge),
          ],
          AppSpacing.gapXl,
          task.completed
              ? LifeSecondaryButton(
                  label: l10n.taskMarkNotDone,
                  icon: Icons.undo,
                  onPressed: () => controller.setCompleted(task.id, false),
                )
              : LifePrimaryButton(
                  label: l10n.taskMarkDone,
                  icon: Icons.check,
                  onPressed: () {
                    controller.setCompleted(task.id, true);
                    LifeSnackbar.show(context, l10n.taskCompletedSnack);
                  },
                ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Icon(icon, size: AppSizes.iconMd, color: Theme.of(context).colorScheme.onSurfaceVariant),
        AppSpacing.gapMd,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: text.bodySmall),
              Text(value, style: text.bodyLarge),
            ],
          ),
        ),
      ],
    );
  }
}
