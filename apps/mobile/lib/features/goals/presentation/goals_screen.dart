import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/goals_controller.dart';
import 'goal_labels.dart';

class GoalsScreen extends ConsumerStatefulWidget {
  const GoalsScreen({super.key});

  @override
  ConsumerState<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends ConsumerState<GoalsScreen> {
  bool _showCompleted = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final all = ref.watch(goalsProvider);
    final goals = all.where((g) => g.completed == _showCompleted).toList();

    return Scaffold(
      appBar: AppBar(title: Text(l10n.goalsTitle)),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'goals-add',
        onPressed: () => context.push(AppRoutes.newGoal),
        icon: const Icon(Icons.add),
        label: Text(l10n.actionAddGoal),
      ),
      body: LifeScrollBody(
        bottomPadding: AppSpacing.fabClearance,
        children: [
          LifeSegmentedControl<bool>(
            options: [
              LifeSegmentOption(value: false, label: l10n.goalsActive),
              LifeSegmentOption(value: true, label: l10n.goalsCompleted),
            ],
            selected: _showCompleted,
            onChanged: (v) => setState(() => _showCompleted = v),
          ),
          AppSpacing.gapLg,
          LifeInfoPill(
            label: l10n.storagePill,
            sheetTitle: l10n.storageSheetTitle,
            sheetMessage: l10n.storageNotice,
            closeLabel: l10n.close,
            icon: Icons.offline_pin_outlined,
          ),
          AppSpacing.gapLg,
          if (goals.isEmpty)
            _showCompleted
                ? LifeEmptyState(
                    icon: Icons.emoji_events_outlined,
                    title: l10n.goalsCompleted,
                    message: l10n.goalsCompletedEmpty,
                  )
                : LifeEmptyState(
                    icon: Icons.flag_outlined,
                    title: l10n.goalsEmptyTitle,
                    message: l10n.goalsEmptyMessage,
                  )
          else
            for (final (i, goal) in goals.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: LifeEntrance(
                  delayIndex: i,
                  child: LifeGoalCard(
                    title: goal.title,
                    categoryLabel: goalCategoryLabel(l10n, goal.category),
                    progress: goal.progress,
                    progressLabel: goalProgressText(l10n, goal),
                    targetLabel: goalTargetText(context, goal),
                    completed: goal.completed,
                    onTap: () => context.push(AppRoutes.goal(goal.id)),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
