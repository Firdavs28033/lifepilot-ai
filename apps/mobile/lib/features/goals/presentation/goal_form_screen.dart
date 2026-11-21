import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/time/clock.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/goals_controller.dart';
import '../domain/goal.dart';
import 'goal_labels.dart';

/// Create (no [goalId]) or edit a goal. Milestones of an existing goal are
/// managed on its detail screen.
class GoalFormScreen extends ConsumerStatefulWidget {
  const GoalFormScreen({super.key, this.goalId});

  final String? goalId;

  @override
  ConsumerState<GoalFormScreen> createState() => _GoalFormScreenState();
}

class _GoalFormScreenState extends ConsumerState<GoalFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _milestone = TextEditingController();
  final List<String> _milestones = [];
  GoalCategory _category = GoalCategory.personalGrowth;
  DateTime? _target;
  Goal? _existing;
  bool _missing = false;
  bool _submitted = false;

  DateTime get _today => LocalDates.dateOnly(ref.read(clockProvider)());

  @override
  void initState() {
    super.initState();
    final id = widget.goalId;
    if (id == null) return;
    final goal = ref.read(goalByIdProvider(id));
    if (goal == null) {
      _missing = true;
      return;
    }
    _existing = goal;
    _title.text = goal.title;
    _description.text = goal.description ?? '';
    _category = goal.category;
    _target = goal.targetDate;
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _milestone.dispose();
    super.dispose();
  }

  bool get _targetInPast {
    final target = _target;
    // Editing keeps an existing past target valid; only new choices are checked.
    if (target == null || target == _existing?.targetDate) return false;
    return target.isBefore(_today);
  }

  Future<void> _pickTarget() async {
    final today = _today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _target != null && !_target!.isBefore(today) ? _target! : today,
      firstDate: today,
      lastDate: DateTime(today.year + 30),
    );
    if (picked != null) setState(() => _target = LocalDates.dateOnly(picked));
  }

  void _addMilestone() {
    final t = _milestone.text.trim();
    if (t.isEmpty || _milestones.length >= Goal.maxMilestones) return;
    setState(() {
      _milestones.add(t);
      _milestone.clear();
    });
  }

  void _save() {
    setState(() => _submitted = true);
    if (!_formKey.currentState!.validate() || _targetInPast) return;
    final controller = ref.read(goalsProvider.notifier);
    final existing = _existing;
    if (existing == null) {
      _addMilestone();
      controller.add(
        title: _title.text,
        category: _category,
        description: _description.text,
        targetDate: _target,
        milestoneTitles: _milestones,
      );
    } else {
      controller.update(
        existing.copyWith(
          title: _title.text,
          description: () => _description.text,
          category: _category,
          targetDate: () => _target,
        ),
      );
    }
    LifeSnackbar.show(context, AppLocalizations.of(context).goalSaved);
    context.pop();
  }

  /// Field snapshot taken on first build; leaving with a different one asks first.
  String? _initial;

  String _signature() => [
    _title.text,
    _description.text,
    _category,
    _target,
    _milestones.join('/'),
    _milestone.text,
  ].join('|');

  bool get _dirty => _initial != null && _signature() != _initial;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_missing) {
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

    _initial ??= _signature();
    return LifeDiscardGuard(
      isDirty: () => _dirty,
      title: l10n.discardTitle,
      message: l10n.discardMessage,
      discardLabel: l10n.discardConfirm,
      keepLabel: l10n.keepEditing,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_existing == null ? l10n.goalNewTitle : l10n.goalEditTitle),
          actions: [
            TextButton(key: const Key('goal-save'), onPressed: _save, child: Text(l10n.save)),
          ],
        ),
        body: Form(
          key: _formKey,
          child: LifeScrollBody(
            children: [
              LifeTextField(
                key: const Key('goal-title'),
                controller: _title,
                label: l10n.goalFieldTitle,
                hint: l10n.goalFieldTitleHint,
                maxLength: Goal.maxTitleLength + 1,
                autofocus: _existing == null,
                validator: (v) {
                  final errors = validateGoal(title: v ?? '', today: _today);
                  if (errors.contains(GoalFieldError.titleRequired)) return l10n.errorTitleRequired;
                  if (errors.contains(GoalFieldError.titleTooLong)) {
                    return l10n.errorTitleTooLong(Goal.maxTitleLength.toString());
                  }
                  return null;
                },
              ),
              AppSpacing.gapLg,
              LifeTextField(
                controller: _description,
                label: l10n.optionalField(l10n.goalFieldDescription),
                maxLines: 3,
                maxLength: 1000,
              ),
              AppSpacing.gapXl,
              Text(l10n.goalFieldCategory, style: text.labelLarge),
              AppSpacing.gapSm,
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final c in GoalCategory.values)
                    ChoiceChip(
                      avatar: Icon(goalCategoryIcon(c), size: AppSizes.iconSm),
                      label: Text(goalCategoryLabel(l10n, c)),
                      selected: _category == c,
                      onSelected: (_) => setState(() => _category = c),
                    ),
                ],
              ),
              AppSpacing.gapXl,
              LifePickerField(
                label: l10n.optionalField(l10n.goalFieldTarget),
                value: _target == null ? l10n.goalNoTarget : LifeFormat.fullDate(context, _target!),
                icon: Icons.event_outlined,
                onTap: _pickTarget,
                onClear: _target == null ? null : () => setState(() => _target = null),
                clearLabel: l10n.clearValue,
                errorText: _submitted && _targetInPast ? l10n.errorTargetInPast : null,
              ),
              if (_existing == null) ...[
                AppSpacing.gapXl,
                Text(l10n.optionalField(l10n.goalFieldMilestones), style: text.labelLarge),
                AppSpacing.gapSm,
                for (final (i, m) in _milestones.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.radio_button_unchecked),
                    title: Text(m),
                    trailing: IconButton(
                      tooltip: l10n.removeMilestone,
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _milestones.removeAt(i)),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: LifeTextField(
                        key: const Key('goal-milestone-input'),
                        controller: _milestone,
                        label: l10n.goalAddMilestone,
                        hint: l10n.goalMilestoneHint,
                        maxLength: Goal.maxTitleLength,
                        textInputAction: TextInputAction.done,
                      ),
                    ),
                    IconButton(
                      key: const Key('goal-milestone-add'),
                      tooltip: l10n.goalAddMilestone,
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: _addMilestone,
                    ),
                  ],
                ),
              ],
              AppSpacing.gapXl,
              LifePrimaryButton(label: l10n.save, onPressed: _save),
            ],
          ),
        ),
      ),
    );
  }
}
