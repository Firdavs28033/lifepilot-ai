import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/time/clock.dart';
import '../../../../core/ui/ui.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../application/habits_controller.dart';
import '../../domain/habit.dart';

/// Today's scheduled habits as a checklist. Shared by Habits and Today.
class HabitChecklist extends ConsumerWidget {
  const HabitChecklist({super.key, required this.emptyMessage});

  final String emptyMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final today = LocalDates.dateOnly(ref.watch(clockProvider)());
    final habits = ref.watch(habitsProvider).where((h) => h.isScheduledOn(today)).toList();
    if (habits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Text(emptyMessage, style: Theme.of(context).textTheme.bodySmall),
      );
    }
    return Column(
      children: [
        for (final habit in habits)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: LifeHabitTile(
              key: ValueKey('habit-${habit.id}'),
              title: habit.name,
              checked: habit.statusOn(today, today: today) == HabitDayStatus.completed,
              toggleSemanticLabel: l10n.habitToggleLabel(habit.name),
              subtitle: l10n.habitStreak(habit.currentStreak(today)),
              onToggle: (done) => ref.read(habitsProvider.notifier).toggleToday(habit.id, done),
              onTap: () => context.push(AppRoutes.habit(habit.id)),
            ),
          ),
      ],
    );
  }
}
