import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/time/clock.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../ai/ai.dart';
import '../../goals/goals.dart';
import '../../habits/habits.dart';
import '../../planner/planner.dart';

String greetingFor(AppLocalizations l10n, DayPart part) => switch (part) {
  DayPart.morning => l10n.greetingMorning,
  DayPart.afternoon => l10n.greetingAfternoon,
  DayPart.evening => l10n.greetingEvening,
};

/// The daily dashboard. Shows only data the user recorded; nothing is invented.
///
/// Hierarchy: greeting → progress → priorities → create → schedule → habits →
/// activity → goals → AI placeholder → features coming later.
class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    final today = LocalDates.dateOnly(now);
    final tasks = ref.watch(tasksForDayProvider(today));
    final habits = ref.watch(habitsProvider);
    final activeGoals = ref.watch(goalsProvider).where((g) => !g.completed).length;
    final name = ref.watch(appPreferencesProvider.select((p) => p.displayName));

    final done = tasks.where((t) => t.completed).length;
    final scheduledHabits = habits.where((h) => h.isScheduledOn(today)).toList();
    final habitsDone = scheduledHabits
        .where((h) => h.statusOn(today, today: today) == HabitDayStatus.completed)
        .length;

    final greeting = greetingFor(l10n, dayPartFor(now));
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        titleSpacing: AppSpacing.lg,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              LifeFormat.fullDate(context, now),
              style: text.labelLarge?.copyWith(color: colors.accent),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              name == null ? greeting : l10n.greetingWithName(greeting, name),
              key: const Key('today-greeting'),
              style: text.headlineSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: l10n.notificationsTooltip,
            icon: const Icon(Icons.notifications_none),
            onPressed: () => context.push(AppRoutes.notifications),
          ),
          IconButton(
            tooltip: l10n.profileTooltip,
            onPressed: () => context.go(AppRoutes.profile),
            icon: CircleAvatar(
              radius: 16,
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: name == null
                  ? Icon(Icons.person_outline, size: AppSizes.iconMd, color: colors.accent)
                  : Text(
                      name.characters.first.toUpperCase(),
                      style: text.labelLarge?.copyWith(color: colors.accent),
                    ),
            ),
          ),
          AppSpacing.gapSm,
        ],
      ),
      body: LifeScrollBody(
        children: [
          LifeEntrance(
            child: _ProgressCard(done: done, total: tasks.length),
          ),
          if (tasks.isNotEmpty) ...[
            AppSpacing.gapLg,
            LifeEntrance(delayIndex: 1, child: _PrioritiesCard(tasks: tasks)),
          ],
          AppSpacing.gapXl,
          LifeSectionHeader(title: l10n.todayCreateTitle),
          Row(
            children: [
              Expanded(
                child: LifeQuickActionTile(
                  key: const Key('qa-task'),
                  icon: Icons.add_task,
                  label: l10n.quickTask,
                  semanticLabel: l10n.actionAddTask,
                  onTap: () => context.push(AppRoutes.newTask),
                ),
              ),
              AppSpacing.gapMd,
              Expanded(
                child: LifeQuickActionTile(
                  key: const Key('qa-goal'),
                  icon: Icons.flag_outlined,
                  label: l10n.quickGoal,
                  semanticLabel: l10n.actionAddGoal,
                  onTap: () => context.push(AppRoutes.newGoal),
                ),
              ),
              AppSpacing.gapMd,
              Expanded(
                child: LifeQuickActionTile(
                  key: const Key('qa-habit'),
                  icon: Icons.repeat,
                  label: l10n.quickHabit,
                  semanticLabel: l10n.actionAddHabit,
                  onTap: () => context.push(AppRoutes.newHabit),
                ),
              ),
            ],
          ),
          AppSpacing.gapXl,
          LifeSectionHeader(
            title: l10n.scheduleTitle,
            actionLabel: tasks.isEmpty ? null : l10n.seeAll,
            onAction: () => context.go(AppRoutes.planner),
          ),
          if (tasks.isEmpty)
            Text(l10n.scheduleEmptyMessage, style: text.bodySmall)
          else
            for (final t in tasks)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: PlannerTaskTile(task: t),
              ),
          AppSpacing.gapXl,
          LifeSectionHeader(
            title: l10n.habitsTitle,
            actionLabel: l10n.seeAll,
            onAction: () => context.push(AppRoutes.habits),
          ),
          HabitChecklist(emptyMessage: l10n.habitsTodayEmpty),
          if (scheduledHabits.isEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => context.push(AppRoutes.newHabit),
                icon: const Icon(Icons.add),
                label: Text(l10n.habitsTodayAdd),
              ),
            ),
          AppSpacing.gapXl,
          LifeSectionHeader(title: l10n.activityTitle),
          Row(
            children: [
              Expanded(
                child: LifeStatCard(
                  icon: Icons.task_alt,
                  label: l10n.activityTasksDone,
                  value: '$done / ${tasks.length}',
                ),
              ),
              AppSpacing.gapMd,
              Expanded(
                child: LifeStatCard(
                  icon: Icons.repeat,
                  label: l10n.activityHabitsDone,
                  value: '$habitsDone / ${scheduledHabits.length}',
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          Text(l10n.activityNote, style: text.bodySmall),
          AppSpacing.gapXl,
          LifeSettingsGroup(
            children: [
              LifeSettingsTile(
                icon: Icons.flag_outlined,
                title: l10n.goalsTitle,
                subtitle: l10n.goalsEntrySubtitle(activeGoals),
                onTap: () => context.push(AppRoutes.goals),
              ),
            ],
          ),
          AppSpacing.gapLg,
          const _AiPreviewCard(),
          AppSpacing.gapXl,
          const _ComingSoon(),
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    final ratio = total == 0 ? null : done / total;
    final percent = ratio == null ? null : LifeFormat.percent(context, ratio);
    return LifeCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Row(
        children: [
          LifeProgressRing(
            key: const Key('today-progress'),
            value: ratio,
            semanticLabel: percent == null
                ? l10n.progressRingEmpty
                : l10n.progressRingLabel(percent),
            size: 96,
            strokeWidth: 10,
            center: Text(
              percent ?? '—',
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          AppSpacing.gapLg,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.todayProgressTitle,
                  style: text.labelLarge?.copyWith(color: colors.textSecondary),
                ),
                AppSpacing.gapXs,
                Text(
                  total == 0
                      ? l10n.todayProgressEmpty
                      : l10n.todayProgressValue(done.toString(), total.toString()),
                  style: total == 0 ? text.bodyMedium : text.titleMedium,
                ),
                if (total == 0) ...[
                  AppSpacing.gapSm,
                  FilledButton.tonalIcon(
                    key: const Key('today-first-task'),
                    onPressed: () => context.push(AppRoutes.newTask),
                    icon: const Icon(Icons.add, size: AppSizes.iconMd),
                    label: Text(l10n.todayFirstTaskCta),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, AppSizes.minTouchTarget),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Top three open tasks — the most prominent block after progress.
class _PrioritiesCard extends ConsumerWidget {
  const _PrioritiesCard({required this.tasks});

  final List<PlannerTask> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final colors = LifeColors.of(context);
    final priorities = topPriorities(tasks);
    return LifeCard(
      color: scheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.star_outline, size: AppSizes.iconMd, color: colors.accent),
              AppSpacing.gapSm,
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(l10n.prioritiesTitle, style: text.titleMedium),
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          if (priorities.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm, right: AppSpacing.lg),
              child: Text(l10n.prioritiesAllDone, style: text.bodyMedium),
            )
          else
            for (final (i, t) in priorities.indexed) _PriorityRow(rank: i + 1, task: t),
        ],
      ),
    );
  }
}

class _PriorityRow extends ConsumerWidget {
  const _PriorityRow({required this.rank, required this.task});

  final int rank;
  final PlannerTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: AppRadius.mdAll,
      onTap: () => context.push(AppRoutes.task(task.id)),
      child: Row(
        children: [
          Semantics(
            label: l10n.priorityRank(rank.toString()),
            excludeSemantics: true,
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
              child: Text('$rank', style: text.labelLarge?.copyWith(color: scheme.onPrimary)),
            ),
          ),
          AppSpacing.gapMd,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  style: text.titleSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${taskTimeLabel(context, task)} · ${taskPriorityLabel(l10n, task.priority)}',
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
          LifeCheck(
            checked: task.completed,
            semanticLabel: l10n.taskToggleLabel(task.title),
            onChanged: (done) {
              ref.read(tasksProvider.notifier).setCompleted(task.id, done);
              if (done) LifeSnackbar.show(context, l10n.taskCompletedSnack);
            },
          ),
        ],
      ),
    );
  }
}

class _AiPreviewCard extends ConsumerWidget {
  const _AiPreviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(aiAccessProvider).ready) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [AiPendingSuggestionsCard(), MorningBriefingCard()],
      );
    }
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    return LifeCard(
      color: colors.surfaceMuted,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, color: colors.accent, size: AppSizes.iconMd),
              AppSpacing.gapSm,
              Expanded(child: Text(l10n.aiPreviewTitle, style: text.titleSmall)),
              LifeBadge(label: l10n.aiStatusOff),
            ],
          ),
          AppSpacing.gapSm,
          Text(l10n.aiPreviewBody, style: text.bodySmall),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => context.go(AppRoutes.coach),
              child: Text(l10n.aiPreviewAction),
            ),
          ),
        ],
      ),
    );
  }
}

/// Features planned for later phases, grouped and clearly marked — never
/// presented as working buttons.
class _ComingSoon extends StatelessWidget {
  const _ComingSoon();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void explain(IconData icon, String message) => showLifeNotAvailableSheet(
      context,
      icon: icon,
      title: l10n.notAvailableTitle,
      message: message,
      closeLabel: l10n.close,
    );
    return LifeSettingsGroup(
      title: l10n.todayComingSoonTitle,
      children: [
        LifeSettingsTile(
          key: const Key('qa-focus'),
          icon: Icons.timer_outlined,
          title: l10n.quickFocus,
          trailing: LifeBadge(label: l10n.soonBadge),
          onTap: () => explain(Icons.timer_outlined, l10n.focusUnavailableMessage),
        ),
        LifeSettingsTile(
          key: const Key('qa-activity'),
          icon: Icons.edit_note,
          title: l10n.quickActivity,
          trailing: LifeBadge(label: l10n.soonBadge),
          onTap: () => explain(Icons.edit_note, l10n.activityUnavailableMessage),
        ),
      ],
    );
  }
}
