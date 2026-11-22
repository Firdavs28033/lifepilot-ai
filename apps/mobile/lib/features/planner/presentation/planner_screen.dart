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
import '../application/tasks_controller.dart';
import 'widgets/planner_task_tile.dart';

enum PlannerView { day, week }

class PlannerScreen extends ConsumerStatefulWidget {
  const PlannerScreen({super.key});

  @override
  ConsumerState<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends ConsumerState<PlannerScreen> {
  DateTime? _selected;
  PlannerView _view = PlannerView.day;

  DateTime get _today => LocalDates.dateOnly(ref.read(clockProvider)());

  Future<void> _pickDate(DateTime current) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year - 5),
      lastDate: DateTime(current.year + 5),
    );
    if (picked != null) setState(() => _selected = LocalDates.dateOnly(picked));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final today = _today;
    final selected = _selected ?? today;
    final firstWeekday = LifeFormat.firstWeekday(
      context,
      ref.watch(appPreferencesProvider.select((p) => p.weekStart)),
    );
    final tasks = ref.watch(tasksProvider);
    final marked = {for (final t in tasks) t.date};

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.plannerTitle),
        actions: [
          TextButton(
            onPressed: LocalDates.isSameDay(selected, today)
                ? null
                : () => setState(() => _selected = today),
            child: Text(l10n.plannerJumpToday),
          ),
          if (ref.watch(aiAccessProvider).ready)
            IconButton(
              key: const Key('planner-ai-plan'),
              tooltip: l10n.aiPlanAction,
              icon: const Icon(Icons.auto_awesome_outlined),
              onPressed: () => requestAiPlan(context, ref, selected),
            ),
          IconButton(
            tooltip: l10n.pickDate,
            icon: const Icon(Icons.event_outlined),
            onPressed: () => _pickDate(selected),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'planner-add',
        onPressed: () => context.push(AppRoutes.newTaskOn(selected)),
        icon: const Icon(Icons.add),
        label: Text(l10n.actionAddTask),
      ),
      body: LifeScrollBody(
        bottomPadding: AppSpacing.fabClearance,
        children: [
          Semantics(
            header: true,
            child: Text(
              LifeFormat.monthYear(context, selected),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          AppSpacing.gapMd,
          LifeCard(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: LifeDateSelector(
              selected: selected,
              today: today,
              firstWeekday: firstWeekday,
              markedDays: marked,
              previousWeekLabel: l10n.previousWeek,
              nextWeekLabel: l10n.nextWeek,
              onSelected: (d) => setState(() => _selected = LocalDates.dateOnly(d)),
            ),
          ),
          AppSpacing.gapMd,
          LifeSegmentedControl<PlannerView>(
            key: const Key('planner-view'),
            options: [
              LifeSegmentOption(value: PlannerView.day, label: l10n.plannerDay),
              LifeSegmentOption(value: PlannerView.week, label: l10n.plannerWeek),
            ],
            selected: _view,
            onChanged: (v) => setState(() => _view = v),
          ),
          AppSpacing.gapMd,
          LifeInfoPill(
            label: l10n.storagePill,
            sheetTitle: l10n.storageSheetTitle,
            sheetMessage: l10n.storageNotice,
            closeLabel: l10n.close,
            icon: Icons.offline_pin_outlined,
          ),
          AppSpacing.gapLg,
          if (_view == PlannerView.day) ...[
            Text(
              LifeFormat.fullDate(context, selected),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            AppSpacing.gapSm,
          ],
          if (_view == PlannerView.day)
            _DayList(day: selected)
          else
            for (final day in LocalDates.weekOf(selected, firstWeekday)) _WeekDaySection(day: day),
        ],
      ),
    );
  }
}

class _DayList extends ConsumerWidget {
  const _DayList({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tasks = ref.watch(tasksForDayProvider(day));
    if (tasks.isEmpty) {
      // No button here: the floating "Add task" is the single primary action.
      return LifeEmptyState(
        compact: true,
        icon: Icons.event_available_outlined,
        title: l10n.plannerDayEmptyTitle,
        message: l10n.plannerDayEmptyMessage,
      );
    }
    return Column(
      children: [
        for (final (i, task) in tasks.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: LifeEntrance(
              delayIndex: i,
              child: PlannerTaskTile(task: task),
            ),
          ),
      ],
    );
  }
}

class _WeekDaySection extends ConsumerWidget {
  const _WeekDaySection({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tasks = ref.watch(tasksForDayProvider(day));
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(LifeFormat.fullDate(context, day), style: text.titleSmall),
                ),
              ),
              Text(l10n.taskCount(tasks.length), style: text.bodySmall),
            ],
          ),
          AppSpacing.gapSm,
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: PlannerTaskTile(task: task, showCategory: false),
            ),
          if (tasks.isEmpty) const Divider(),
        ],
      ),
    );
  }
}
