import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/time/clock.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/habits_controller.dart';
import '../domain/habit.dart';
import 'habit_labels.dart';

class HabitDetailScreen extends ConsumerWidget {
  const HabitDetailScreen({super.key, required this.habitId});

  final String habitId;

  /// Tap cycle for a past, scheduled day: not recorded → done → missed → not recorded.
  static HabitMark? nextMark(HabitDayStatus current) => switch (current) {
    HabitDayStatus.unknown => HabitMark.done,
    HabitDayStatus.completed => HabitMark.missed,
    _ => null,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final habit = ref.watch(habitByIdProvider(habitId));
    if (habit == null) {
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
    final today = LocalDates.dateOnly(ref.watch(clockProvider)());
    final firstWeekday = LifeFormat.firstWeekday(
      context,
      ref.watch(appPreferencesProvider.select((p) => p.weekStart)),
    );
    final controller = ref.read(habitsProvider.notifier);
    final week = LocalDates.weekOf(today, firstWeekday);

    Future<void> delete() async {
      final confirmed = await LifeConfirmationDialog.show(
        context,
        title: l10n.habitDeleteTitle,
        message: l10n.deleteConfirmMessage,
        confirmLabel: l10n.delete,
        cancelLabel: l10n.cancel,
        destructive: true,
      );
      if (!confirmed || !context.mounted) return;
      await controller.delete(habit.id);
      if (!context.mounted) return;
      LifeSnackbar.show(context, l10n.habitDeleted);
      context.pop();
    }

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: l10n.edit,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push(AppRoutes.editHabit(habit.id)),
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
          Text(habit.name, style: text.headlineSmall),
          AppSpacing.gapXs,
          Text(habitScheduleText(context, habit, firstWeekday), style: text.bodyMedium),
          if (habit.note != null) ...[AppSpacing.gapSm, Text(habit.note!, style: text.bodySmall)],
          AppSpacing.gapLg,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: LifeBadge(
              label: l10n.habitStreak(habit.currentStreak(today)),
              icon: Icons.local_fire_department_outlined,
              tone: LifeTone.accent,
            ),
          ),
          AppSpacing.gapXl,
          LifeSectionHeader(title: l10n.habitWeekTitle),
          LifeCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    for (final day in week)
                      Expanded(
                        child: _DayCell(
                          day: day,
                          status: habit.statusOn(day, today: today),
                          onTap: () {
                            final status = habit.statusOn(day, today: today);
                            if (status == HabitDayStatus.upcoming ||
                                status == HabitDayStatus.notScheduled) {
                              return;
                            }
                            controller.setMark(habit.id, day, nextMark(status));
                          },
                        ),
                      ),
                  ],
                ),
                AppSpacing.gapLg,
                Wrap(
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final s in HabitDayStatus.values)
                      LifeBadge(
                        label: habitStatusLabel(l10n, s),
                        icon: habitStatusIcon(s),
                        tone: habitStatusTone(s),
                      ),
                  ],
                ),
              ],
            ),
          ),
          AppSpacing.gapMd,
          LifeNotice(message: l10n.habitHistoryHint, icon: Icons.favorite_outline),
        ],
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day, required this.status, required this.onTap});

  final DateTime day;
  final HabitDayStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tone = lifeToneColors(context, habitStatusTone(status));
    final interactive = status != HabitDayStatus.upcoming && status != HabitDayStatus.notScheduled;
    final text = Theme.of(context).textTheme;
    return Semantics(
      label: l10n.habitDaySemantics(
        LifeFormat.fullDate(context, day),
        habitStatusLabel(l10n, status),
      ),
      button: interactive,
      excludeSemantics: true,
      child: InkResponse(
        onTap: interactive ? onTap : null,
        radius: AppSizes.minTouchTarget / 2,
        child: Column(
          children: [
            FittedBox(child: Text(LifeFormat.weekdayShort(context, day), style: text.labelSmall)),
            AppSpacing.gapXs,
            AnimatedContainer(
              duration: AppMotion.duration(context, AppMotion.medium),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: status == HabitDayStatus.completed ? tone.fg : tone.bg,
                shape: BoxShape.circle,
                border: status == HabitDayStatus.unknown
                    ? Border.all(color: Theme.of(context).colorScheme.outline)
                    : null,
              ),
              child: Icon(
                habitStatusIcon(status),
                size: AppSizes.iconSm,
                color: status == HabitDayStatus.completed
                    ? Theme.of(context).colorScheme.surface
                    : tone.fg,
              ),
            ),
            AppSpacing.gapXs,
            Text('${day.day}', style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
