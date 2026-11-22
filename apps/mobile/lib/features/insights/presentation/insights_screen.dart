import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/time/clock.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../ai/ai.dart';
import '../../goals/goals.dart';
import '../../planner/planner.dart';
import '../application/insights.dart';

/// Deterministic, on-device insights. No sample data in the normal
/// experience and no composite "life score" (decision 18).
class InsightsScreen extends ConsumerWidget {
  const InsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final firstWeekday = LifeFormat.firstWeekday(
      context,
      ref.watch(appPreferencesProvider.select((p) => p.weekStart)),
    );
    final snap = ref.watch(insightsProvider(firstWeekday));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.insightsTitle)),
      body: LifeScrollBody(
        children: snap.hasAnyData
            ? [
                ..._content(context, l10n, snap, ref.watch(clockProvider)()),
                AppSpacing.gapXl,
                const AiReviewsSection(),
              ]
            : [
                LifeEmptyState(
                  key: const Key('insights-empty'),
                  icon: Icons.insights_outlined,
                  title: l10n.insightsEmptyTitle,
                  message: l10n.insightsEmptyMessage,
                  actionLabel: l10n.insightsCtaTask,
                  onAction: () => context.push(AppRoutes.newTask),
                  secondaryLabel: l10n.insightsCtaHabit,
                  onSecondary: () => context.push(AppRoutes.newHabit),
                ),
                Text(
                  l10n.insightsEmptyHint,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    AppLocalizations l10n,
    InsightsSnapshot snap,
    DateTime now,
  ) {
    final text = Theme.of(context).textTheme;
    final today = LocalDates.dateOnly(now);
    final todayRatio = snap.today.ratio;
    final habitRate = snap.habits.rate;

    String duration(int minutes) => minutes >= 60
        ? l10n.durationHoursMinutes((minutes ~/ 60).toString(), (minutes % 60).toString())
        : l10n.durationMinutes(minutes.toString());

    return [
      Row(
        children: [
          Expanded(
            child: LifeStatCard(
              icon: Icons.today_outlined,
              label: l10n.insightsTodayCompletion,
              value: todayRatio == null ? '—' : LifeFormat.percent(context, todayRatio),
              caption: todayRatio == null
                  ? l10n.insightsNoTasksToday
                  : l10n.todayProgressValue(
                      snap.today.done.toString(),
                      snap.today.total.toString(),
                    ),
            ),
          ),
          AppSpacing.gapMd,
          Expanded(
            child: LifeStatCard(
              icon: Icons.repeat,
              label: l10n.insightsHabitTitle,
              value: habitRate == null ? '—' : LifeFormat.percent(context, habitRate),
              caption: habitRate == null ? l10n.noDataShort : null,
            ),
          ),
        ],
      ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsWeeklyTitle),
      LifeCard(
        child: LifeBarChart(
          semanticLabel: l10n.insightsWeeklyChartLabel,
          data: [
            for (final d in snap.week)
              LifeBarDatum(
                label: LifeFormat.weekdayShort(context, d.date),
                value: d.ratio,
                highlight: LocalDates.isSameDay(d.date, today),
              ),
          ],
        ),
      ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsTrendTitle),
      LifeCard(
        child: Text(
          l10n.insightsTrendValue(
            snap.completedThisWeek.toString(),
            snap.completedLastWeek.toString(),
          ),
          style: text.bodyLarge,
        ),
      ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsHabitTitle),
      LifeCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.insightsHabitValue(
                snap.habits.completed.toString(),
                snap.habits.missed.toString(),
                snap.habits.unrecorded.toString(),
              ),
              style: text.bodyLarge,
            ),
            AppSpacing.gapSm,
            Text(l10n.insightsHabitFormula, style: text.bodySmall),
          ],
        ),
      ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsGoalsTitle),
      if (snap.activeGoals.isEmpty)
        Text(l10n.insightsGoalsEmpty, style: text.bodySmall)
      else
        for (final g in snap.activeGoals)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: LifeGoalCard(
              title: g.title,
              categoryLabel: goalCategoryLabel(l10n, g.category),
              progress: g.progress,
              progressLabel: goalProgressText(l10n, g),
            ),
          ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsTimeTitle),
      LifeCard(
        child: snap.plannedMinutesByCategory.isEmpty
            ? Text(l10n.insightsTimeEmpty, style: text.bodySmall)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LifeDistributionBar(
                    segments: [
                      for (final c in TaskCategory.values)
                        LifeSegment(
                          label: taskCategoryLabel(l10n, c),
                          value: (snap.plannedMinutesByCategory[c] ?? 0).toDouble(),
                          valueLabel: duration(snap.plannedMinutesByCategory[c] ?? 0),
                        ),
                    ],
                  ),
                  if (snap.tasksWithoutEndTime > 0) ...[
                    AppSpacing.gapMd,
                    Text(
                      l10n.insightsTimeExcluded(snap.tasksWithoutEndTime),
                      style: text.bodySmall,
                    ),
                  ],
                ],
              ),
      ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsBalanceTitle),
      LifeCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (snap.tasksByCategory.isNotEmpty) ...[
              LifeDistributionBar(
                segments: [
                  for (final c in TaskCategory.values)
                    LifeSegment(
                      label: taskCategoryLabel(l10n, c),
                      value: (snap.tasksByCategory[c] ?? 0).toDouble(),
                      valueLabel: LifeFormat.percent(
                        context,
                        (snap.tasksByCategory[c] ?? 0) / snap.tasksThisWeek,
                      ),
                    ),
                ],
              ),
              AppSpacing.gapMd,
            ],
            Text(l10n.insightsBalanceNote, style: text.bodySmall),
          ],
        ),
      ),
      AppSpacing.gapXl,
      LifeSectionHeader(title: l10n.insightsReviewTitle),
      LifeCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.insightsDailyReview(
                snap.today.done.toString(),
                snap.today.total.toString(),
                snap.habitsDoneToday.toString(),
                snap.habitsScheduledToday.toString(),
              ),
              style: text.bodyMedium,
            ),
            AppSpacing.gapSm,
            Text(
              l10n.insightsWeeklyReview(
                snap.completedThisWeek.toString(),
                snap.tasksThisWeek.toString(),
              ),
              style: text.bodyMedium,
            ),
          ],
        ),
      ),
    ];
  }
}
