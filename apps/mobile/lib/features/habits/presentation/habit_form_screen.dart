import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/habits_controller.dart';
import '../domain/habit.dart';
import 'habit_labels.dart';

class HabitFormScreen extends ConsumerStatefulWidget {
  const HabitFormScreen({super.key, this.habitId});

  final String? habitId;

  @override
  ConsumerState<HabitFormScreen> createState() => _HabitFormScreenState();
}

class _HabitFormScreenState extends ConsumerState<HabitFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _note = TextEditingController();
  Set<int> _days = {...Habit.everyDay};
  Habit? _existing;
  bool _missing = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    final id = widget.habitId;
    if (id == null) return;
    final habit = ref.read(habitByIdProvider(id));
    if (habit == null) {
      _missing = true;
      return;
    }
    _existing = habit;
    _name.text = habit.name;
    _note.text = habit.note ?? '';
    _days = {...habit.weekdays};
  }

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    setState(() => _submitted = true);
    if (!_formKey.currentState!.validate() || _days.isEmpty) return;
    final controller = ref.read(habitsProvider.notifier);
    final existing = _existing;
    if (existing == null) {
      controller.add(name: _name.text, weekdays: _days, note: _note.text);
    } else {
      controller.update(
        existing.copyWith(
          name: _name.text,
          weekdays: Set.unmodifiable(_days),
          note: () => _note.text,
        ),
      );
    }
    LifeSnackbar.show(context, AppLocalizations.of(context).habitSaved);
    context.pop();
  }

  /// Field snapshot taken on first build; leaving with a different one asks first.
  String? _initial;

  String _signature() => [_name.text, _note.text, (_days.toList()..sort()).join(',')].join('|');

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
    final firstWeekday = LifeFormat.firstWeekday(
      context,
      ref.watch(appPreferencesProvider.select((p) => p.weekStart)),
    );

    _initial ??= _signature();
    return LifeDiscardGuard(
      isDirty: () => _dirty,
      title: l10n.discardTitle,
      message: l10n.discardMessage,
      discardLabel: l10n.discardConfirm,
      keepLabel: l10n.keepEditing,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_existing == null ? l10n.habitNewTitle : l10n.habitEditTitle),
          actions: [
            TextButton(key: const Key('habit-save'), onPressed: _save, child: Text(l10n.save)),
          ],
        ),
        body: Form(
          key: _formKey,
          child: LifeScrollBody(
            children: [
              LifeTextField(
                key: const Key('habit-name'),
                controller: _name,
                label: l10n.habitFieldName,
                hint: l10n.habitFieldNameHint,
                maxLength: Habit.maxNameLength + 1,
                autofocus: _existing == null,
                validator: (v) {
                  final errors = validateHabit(name: v ?? '', weekdays: _days);
                  if (errors.contains(HabitFieldError.nameRequired)) {
                    return l10n.errorHabitNameRequired;
                  }
                  if (errors.contains(HabitFieldError.nameTooLong)) {
                    return l10n.errorTitleTooLong(Habit.maxNameLength.toString());
                  }
                  return null;
                },
              ),
              AppSpacing.gapXl,
              Row(
                children: [
                  Expanded(child: Text(l10n.habitFieldDays, style: text.labelLarge)),
                  FilterChip(
                    label: Text(l10n.habitEveryDay),
                    selected: _days.length == 7,
                    onSelected: (on) => setState(() => _days = on ? {...Habit.everyDay} : {}),
                  ),
                ],
              ),
              AppSpacing.gapSm,
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final d in orderedWeekdays(firstWeekday))
                    FilterChip(
                      key: Key('habit-day-$d'),
                      label: Text(weekdayName(context, d)),
                      selected: _days.contains(d),
                      onSelected: (on) => setState(() => on ? _days.add(d) : _days.remove(d)),
                    ),
                ],
              ),
              if (_submitted && _days.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    l10n.errorNoDays,
                    style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              AppSpacing.gapXl,
              LifeTextField(
                controller: _note,
                label: l10n.optionalField(l10n.habitFieldNote),
                maxLines: 3,
                maxLength: 500,
              ),
              AppSpacing.gapXl,
              LifePrimaryButton(label: l10n.save, onPressed: _save),
            ],
          ),
        ),
      ),
    );
  }
}
