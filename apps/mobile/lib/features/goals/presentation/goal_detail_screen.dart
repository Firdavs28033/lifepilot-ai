import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../ai/ai.dart';
import '../application/goals_controller.dart';
import '../domain/goal.dart';
import 'goal_labels.dart';

class GoalDetailScreen extends ConsumerStatefulWidget {
  const GoalDetailScreen({super.key, required this.goalId});

  final String goalId;

  @override
  ConsumerState<GoalDetailScreen> createState() => _GoalDetailScreenState();
}

class _GoalDetailScreenState extends ConsumerState<GoalDetailScreen> {
  final _milestone = TextEditingController();

  @override
  void dispose() {
    _milestone.dispose();
    super.dispose();
  }

  Future<void> _delete(Goal goal) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await LifeConfirmationDialog.show(
      context,
      title: l10n.goalDeleteTitle,
      message: l10n.deleteConfirmMessage,
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await ref.read(goalsProvider.notifier).delete(goal.id);
    if (!mounted) return;
    LifeSnackbar.show(context, l10n.goalDeleted);
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final goal = ref.watch(goalByIdProvider(widget.goalId));
    if (goal == null) {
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
    final controller = ref.read(goalsProvider.notifier);
    final progress = goal.progress;

    return Scaffold(
      appBar: AppBar(
        actions: [
          if (ref.watch(aiAccessProvider).ready && !goal.completed)
            IconButton(
              key: const Key('goal-ai-breakdown'),
              tooltip: l10n.aiGoalBreakdownAction,
              icon: const Icon(Icons.auto_awesome_outlined),
              onPressed: () => requestGoalBreakdown(context, ref, goal.id),
            ),
          IconButton(
            tooltip: l10n.edit,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push(AppRoutes.editGoal(goal.id)),
          ),
          IconButton(
            tooltip: l10n.delete,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _delete(goal),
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
                label: goalCategoryLabel(l10n, goal.category),
                icon: goalCategoryIcon(goal.category),
                tone: LifeTone.accent,
              ),
              if (goal.completed)
                LifeBadge(
                  label: l10n.goalAchievedBadge,
                  icon: Icons.emoji_events_outlined,
                  tone: LifeTone.success,
                ),
            ],
          ),
          AppSpacing.gapMd,
          Text(goal.title, style: text.headlineSmall),
          if (goal.description != null) ...[
            AppSpacing.gapSm,
            Text(goal.description!, style: text.bodyLarge),
          ],
          AppSpacing.gapXl,
          LifeCard(
            child: Row(
              children: [
                LifeProgressRing(
                  value: progress,
                  size: 88,
                  strokeWidth: 8,
                  semanticLabel: goalProgressText(l10n, goal),
                  center: Text(
                    progress == null ? '—' : LifeFormat.percent(context, progress),
                    style: text.titleMedium,
                  ),
                ),
                AppSpacing.gapLg,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(goalProgressText(l10n, goal), style: text.bodyLarge),
                      AppSpacing.gapXs,
                      Text(
                        goalTargetText(context, goal) ?? l10n.goalNoTarget,
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          AppSpacing.gapXl,
          LifeSectionHeader(title: l10n.goalFieldMilestones),
          for (final m in goal.milestones)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: LifeTaskTile(
                title: m.title,
                completed: m.done,
                toggleSemanticLabel: l10n.milestoneToggleLabel(m.title),
                onToggle: (_) => controller.toggleMilestone(goal.id, m.id),
                badges: const [],
                onTap: null,
                trailing: PopupMenuButton<_MilestoneAction>(
                  key: Key('milestone-menu-${m.id}'),
                  tooltip: l10n.milestoneOptions,
                  onSelected: (action) async {
                    switch (action) {
                      case _MilestoneAction.rename:
                        final title = await showLifeTextPrompt(
                          context,
                          title: l10n.milestoneRenameTitle,
                          initial: m.title,
                          saveLabel: l10n.save,
                          cancelLabel: l10n.cancel,
                          maxLength: Goal.maxTitleLength,
                          inputKey: const Key('milestone-rename-input'),
                          saveKey: const Key('milestone-rename-save'),
                        );
                        if (title != null) {
                          await controller.renameMilestone(goal.id, m.id, title);
                        }
                      case _MilestoneAction.delete:
                        await controller.removeMilestone(goal.id, m.id);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _MilestoneAction.rename,
                      child: Text(l10n.milestoneRename),
                    ),
                    PopupMenuItem(
                      value: _MilestoneAction.delete,
                      child: Text(l10n.removeMilestone),
                    ),
                  ],
                ),
              ),
            ),
          if (goal.milestones.length < Goal.maxMilestones)
            Row(
              children: [
                Expanded(
                  child: LifeTextField(
                    key: const Key('detail-milestone-input'),
                    controller: _milestone,
                    label: l10n.goalAddMilestone,
                    hint: l10n.goalMilestoneHint,
                    maxLength: Goal.maxTitleLength,
                    textInputAction: TextInputAction.done,
                  ),
                ),
                IconButton(
                  key: const Key('detail-milestone-add'),
                  tooltip: l10n.goalAddMilestone,
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () {
                    controller.addMilestone(goal.id, _milestone.text);
                    _milestone.clear();
                  },
                ),
              ],
            ),
          AppSpacing.gapXl,
          goal.completed
              ? LifeSecondaryButton(
                  label: l10n.goalReopen,
                  icon: Icons.undo,
                  onPressed: () => controller.setCompleted(goal.id, false),
                )
              : LifePrimaryButton(
                  label: l10n.goalMarkComplete,
                  icon: Icons.emoji_events_outlined,
                  onPressed: () => controller.setCompleted(goal.id, true),
                ),
        ],
      ),
    );
  }
}

enum _MilestoneAction { rename, delete }
