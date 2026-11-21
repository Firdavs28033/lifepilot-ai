import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/time/clock.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/tasks_controller.dart';
import '../domain/planner_task.dart';
import 'planner_labels.dart';

/// Create (no [taskId]) or edit an existing task.
class TaskFormScreen extends ConsumerStatefulWidget {
  const TaskFormScreen({super.key, this.taskId, this.initialDate});

  final String? taskId;
  final DateTime? initialDate;

  @override
  ConsumerState<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends ConsumerState<TaskFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _notes = TextEditingController();
  late DateTime _date;
  late TimeOfDay _start;
  TimeOfDay? _end;
  TaskPriority _priority = TaskPriority.medium;
  TaskCategory _category = TaskCategory.personal;
  PlannerTask? _existing;
  bool _missing = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    final now = ref.read(clockProvider)();
    final id = widget.taskId;
    if (id != null) {
      final task = ref.read(tasksProvider.notifier).byId(id);
      if (task == null) {
        _missing = true;
        _date = LocalDates.dateOnly(now);
        _start = const TimeOfDay(hour: 9, minute: 0);
        return;
      }
      _existing = task;
      _title.text = task.title;
      _description.text = task.description ?? '';
      _notes.text = task.notes ?? '';
      _date = task.date;
      _start = TimeOfDay.fromDateTime(task.start);
      _end = task.end == null ? null : TimeOfDay.fromDateTime(task.end!);
      _priority = task.priority;
      _category = task.category;
    } else {
      _date = LocalDates.dateOnly(widget.initialDate ?? now);
      final isToday = LocalDates.isSameDay(_date, now);
      // Next full hour today (capped at 23:00), otherwise 09:00.
      _start = isToday
          ? TimeOfDay(hour: (now.hour + 1).clamp(0, 23), minute: 0)
          : const TimeOfDay(hour: 9, minute: 0);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _notes.dispose();
    super.dispose();
  }

  DateTime _at(TimeOfDay t) => DateTime(_date.year, _date.month, _date.day, t.hour, t.minute);

  Set<TaskFieldError> get _errors =>
      validateTask(title: _title.text, start: _at(_start), end: _end == null ? null : _at(_end!));

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(_date.year - 5),
      lastDate: DateTime(_date.year + 5),
    );
    if (picked != null) setState(() => _date = LocalDates.dateOnly(picked));
  }

  Future<void> _pickTime({required bool end}) async {
    final initial = end
        ? (_end ?? TimeOfDay(hour: (_start.hour + 1).clamp(0, 23), minute: _start.minute))
        : _start;
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return;
    setState(() => end ? _end = picked : _start = picked);
  }

  void _save() {
    setState(() => _submitted = true);
    final valid = _formKey.currentState!.validate();
    if (!valid || _errors.isNotEmpty) return;
    final controller = ref.read(tasksProvider.notifier);
    final start = _at(_start);
    final end = _end == null ? null : _at(_end!);
    final existing = _existing;
    if (existing == null) {
      controller.add(
        title: _title.text,
        start: start,
        end: end,
        description: _description.text,
        notes: _notes.text,
        priority: _priority,
        category: _category,
      );
    } else {
      controller.update(
        existing.copyWith(
          title: _title.text,
          start: start,
          end: () => end,
          description: () => _description.text,
          notes: () => _notes.text,
          priority: _priority,
          category: _category,
        ),
      );
    }
    LifeSnackbar.show(context, AppLocalizations.of(context).taskSaved);
    context.pop();
  }

  /// Field snapshot taken on first build; leaving with a different one asks first.
  String? _initial;

  String _signature() => [
    _title.text,
    _description.text,
    _notes.text,
    _date,
    _start,
    _end,
    _priority,
    _category,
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
    final endError = _submitted && _errors.contains(TaskFieldError.endNotAfterStart)
        ? l10n.errorEndBeforeStart
        : null;

    _initial ??= _signature();
    return LifeDiscardGuard(
      isDirty: () => _dirty,
      title: l10n.discardTitle,
      message: l10n.discardMessage,
      discardLabel: l10n.discardConfirm,
      keepLabel: l10n.keepEditing,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_existing == null ? l10n.taskNewTitle : l10n.taskEditTitle),
          actions: [
            TextButton(key: const Key('task-save'), onPressed: _save, child: Text(l10n.save)),
          ],
        ),
        body: Form(
          key: _formKey,
          child: LifeScrollBody(
            children: [
              LifeTextField(
                key: const Key('task-title'),
                controller: _title,
                label: l10n.taskFieldTitle,
                hint: l10n.taskFieldTitleHint,
                maxLength: PlannerTask.maxTitleLength + 1,
                autofocus: _existing == null,
                validator: (v) =>
                    taskErrorText(l10n, validateTask(title: v ?? '', start: _at(_start))),
              ),
              AppSpacing.gapLg,
              LifeTextField(
                controller: _description,
                label: l10n.optionalField(l10n.taskFieldDescription),
                maxLines: 3,
                maxLength: PlannerTask.maxTextLength,
              ),
              AppSpacing.gapLg,
              LifePickerField(
                label: l10n.taskFieldDate,
                value: LifeFormat.fullDate(context, _date),
                icon: Icons.event_outlined,
                onTap: _pickDate,
              ),
              AppSpacing.gapLg,
              LifePickerField(
                key: const Key('task-start'),
                label: l10n.taskFieldStart,
                value: LifeFormat.timeOfDay(context, _start),
                icon: Icons.schedule,
                onTap: () => _pickTime(end: false),
              ),
              AppSpacing.gapLg,
              if (_end == null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const Key('task-add-end'),
                    onPressed: () => _pickTime(end: true),
                    icon: const Icon(Icons.add),
                    label: Text(l10n.addEndTime),
                  ),
                )
              else
                LifePickerField(
                  key: const Key('task-end'),
                  label: l10n.optionalField(l10n.taskFieldEnd),
                  value: LifeFormat.timeOfDay(context, _end!),
                  icon: Icons.schedule_outlined,
                  onTap: () => _pickTime(end: true),
                  onClear: () => setState(() => _end = null),
                  clearLabel: l10n.removeEndTime,
                  errorText: endError,
                ),
              AppSpacing.gapXl,
              Text(l10n.taskFieldPriority, style: Theme.of(context).textTheme.labelLarge),
              AppSpacing.gapSm,
              LifeSegmentedControl<TaskPriority>(
                options: [
                  for (final p in TaskPriority.values)
                    LifeSegmentOption(value: p, label: taskPriorityLabel(l10n, p)),
                ],
                selected: _priority,
                onChanged: (v) => setState(() => _priority = v),
              ),
              AppSpacing.gapXl,
              Text(l10n.taskFieldCategory, style: Theme.of(context).textTheme.labelLarge),
              AppSpacing.gapSm,
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final c in TaskCategory.values)
                    ChoiceChip(
                      avatar: Icon(taskCategoryIcon(c), size: AppSizes.iconSm),
                      label: Text(taskCategoryLabel(l10n, c)),
                      selected: _category == c,
                      onSelected: (_) => setState(() => _category = c),
                    ),
                ],
              ),
              AppSpacing.gapXl,
              LifeTextField(
                controller: _notes,
                label: l10n.optionalField(l10n.taskFieldNotes),
                maxLines: 4,
                maxLength: PlannerTask.maxTextLength,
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
