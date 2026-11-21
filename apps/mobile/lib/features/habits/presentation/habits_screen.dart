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
import '../application/habits_controller.dart';
import 'habit_labels.dart';
import 'widgets/habit_checklist.dart';

class HabitsScreen extends ConsumerWidget {
  const HabitsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final habits = ref.watch(habitsProvider);
    final today = LocalDates.dateOnly(ref.watch(clockProvider)());
    final firstWeekday = LifeFormat.firstWeekday(
      context,
      ref.watch(appPreferencesProvider.select((p) => p.weekStart)),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.habitsTitle)),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'habits-add',
        onPressed: () => context.push(AppRoutes.newHabit),
        icon: const Icon(Icons.add),
        label: Text(l10n.actionAddHabit),
      ),
      body: LifeScrollBody(
        bottomPadding: AppSpacing.fabClearance,
        children: [
          LifeInfoPill(
            label: l10n.storagePill,
            sheetTitle: l10n.storageSheetTitle,
            sheetMessage: l10n.storageNotice,
            closeLabel: l10n.close,
            icon: Icons.offline_pin_outlined,
          ),
          AppSpacing.gapLg,
          if (habits.isEmpty)
            LifeEmptyState(
              icon: Icons.repeat,
              title: l10n.habitsEmptyTitle,
              message: l10n.habitsEmptyMessage,
            )
          else ...[
            LifeSectionHeader(title: l10n.habitsTodayHeader),
            HabitChecklist(emptyMessage: l10n.habitsTodayEmpty),
            AppSpacing.gapLg,
            LifeSectionHeader(title: l10n.habitsAllHeader),
            for (final (i, h) in habits.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: LifeEntrance(
                  delayIndex: i,
                  child: LifeCard(
                    onTap: () => context.push(AppRoutes.habit(h.id)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(h.name, style: Theme.of(context).textTheme.titleSmall),
                              AppSpacing.gapXs,
                              Text(
                                habitScheduleText(context, h, firstWeekday),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        LifeBadge(
                          label: l10n.habitStreak(h.currentStreak(today)),
                          icon: Icons.local_fire_department_outlined,
                          tone: LifeTone.accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
