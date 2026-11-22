import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/data/ids.dart';
import '../../../core/l10n/formatters.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/ai_controller.dart';
import '../domain/ai_models.dart';
import 'ai_widgets.dart';

const _durations = [15, 25, 30, 45, 60, 90, 120];

String _priorityLabel(AppLocalizations l10n, Object? p) => switch (p) {
  'high' => l10n.priorityHigh,
  'low' => l10n.priorityLow,
  'medium' => l10n.priorityMedium,
  _ => '—',
};

String _date(BuildContext context, Object? iso) =>
    iso is String ? LifeFormat.fullDate(context, DateTime.parse(iso)) : '—';

String _time(BuildContext context, Object? start, Object? end) {
  if (start is! int) return '—';
  final from = LifeFormat.minutesOfDay(context, start);
  return end is int ? '$from – ${LifeFormat.minutesOfDay(context, end)}' : from;
}

String _duration(AppLocalizations l10n, Object? start, Object? end) =>
    start is int && end is int ? l10n.durationMinutes('${end - start}') : l10n.aiRecNoEnd;

/// The title the card leads with: what is created, or the task being changed.
String recommendationTitle(AiProposal p) {
  final d = p.payload;
  return (d['title'] ?? d['content'] ?? p.current?['title'] ?? p.summary).toString();
}

String _issueText(AppLocalizations l10n, AiIssue i) => switch (i.code) {
  'overlap' => l10n.aiRecIssueOverlap(i.withTitles.join(', ')),
  'duplicate' => l10n.aiRecIssueDuplicate,
  'stale' => l10n.aiRecIssueStale,
  'entity_deleted' => l10n.aiRecIssueDeleted,
  'in_past' => l10n.aiRecIssuePast,
  'outside_availability' => l10n.aiRecIssueOutside,
  _ => l10n.aiProposalFailed,
};

/// Old and new values side by side (reschedules and other updates), or just the new values.
class AiActionPreview extends StatelessWidget {
  const AiActionPreview({super.key, required this.proposal});

  final AiProposal proposal;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final p = proposal;
    final d = p.payload;
    final cur = p.current;
    final rows = <(String, String?, String)>[];
    switch (p.actionType) {
      case 'create_task':
        rows
          ..add((l10n.aiRecDate, null, _date(context, d['scheduled_date'])))
          ..add((l10n.aiRecTime, null, _time(context, d['start_minute'], d['end_minute'])))
          ..add((l10n.aiRecDuration, null, _duration(l10n, d['start_minute'], d['end_minute'])))
          ..add((l10n.aiRecPriority, null, _priorityLabel(l10n, d['priority'])));
      case 'reschedule_task':
        rows
          ..add((
            l10n.aiRecDate,
            _date(context, cur?['scheduled_date']),
            _date(context, d['scheduled_date']),
          ))
          ..add((
            l10n.aiRecTime,
            _time(context, cur?['start_minute'], cur?['end_minute']),
            _time(context, d['start_minute'], d['end_minute']),
          ));
      case 'update_priority':
        rows.add((
          l10n.aiRecPriority,
          _priorityLabel(l10n, cur?['priority']),
          _priorityLabel(l10n, d['priority']),
        ));
      case 'update_task':
        if (d['title'] != null) {
          rows.add((l10n.aiRecTitleField, cur?['title']?.toString() ?? '—', '${d['title']}'));
        }
        if (d['priority'] != null) {
          rows.add((
            l10n.aiRecPriority,
            _priorityLabel(l10n, cur?['priority']),
            _priorityLabel(l10n, d['priority']),
          ));
        }
      case 'create_goal':
        for (final m in (d['milestones'] as List<Object?>? ?? const [])) {
          rows.add((l10n.aiActionCreateMilestone, null, '$m'));
        }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final compare = rows.any((r) => r.$2 != null);
    Widget cell(String value, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Text(value, style: strong ? text.bodyMedium : text.bodySmall),
    );
    return Semantics(
      container: true,
      child: Table(
        key: Key('ai-preview-${p.id}'),
        columnWidths: compare
            ? const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth(), 2: FlexColumnWidth()}
            : const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        children: [
          if (compare)
            TableRow(
              children: [
                const SizedBox.shrink(),
                cell(l10n.aiRecCurrent),
                cell(l10n.aiRecProposed, strong: true),
              ],
            ),
          for (final (label, old, value) in rows)
            TableRow(
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
                  child: cell(label),
                ),
                if (compare) cell(old ?? '—'),
                cell(value, strong: true),
              ],
            ),
        ],
      ),
    );
  }
}

/// Lets the user change a suggestion before applying it. Returns the changed fields, or null.
Future<Map<String, Object?>?> showAiActionEditor(BuildContext context, AiProposal proposal) =>
    showModalBottomSheet<Map<String, Object?>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AiActionEditor(proposal: proposal),
    );

class AiActionEditor extends StatefulWidget {
  const AiActionEditor({super.key, required this.proposal});

  final AiProposal proposal;

  @override
  State<AiActionEditor> createState() => _AiActionEditorState();
}

class _AiActionEditorState extends State<AiActionEditor> {
  late final Map<String, dynamic> _d = {...widget.proposal.payload};
  late final _text = TextEditingController(text: (_d['title'] ?? _d['content'] ?? '').toString());

  String get _type => widget.proposal.actionType;
  bool get _scheduled => _type == 'create_task' || _type == 'reschedule_task';
  bool get _hasPriority => _type == 'create_task' || _type == 'update_priority';
  bool get _hasText => !const {'reschedule_task', 'update_priority'}.contains(_type);
  String get _textKey => _type == 'create_memory' ? 'content' : 'title';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  int? get _length {
    final s = _d['start_minute'], e = _d['end_minute'];
    return s is int && e is int ? e - s : null;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final current = DateTime.tryParse('${_d['scheduled_date']}') ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isBefore(now) ? now : current,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(
        () => _d['scheduled_date'] =
            '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-'
            '${picked.day.toString().padLeft(2, '0')}',
      );
    }
  }

  Future<void> _pickTime() async {
    final start = _d['start_minute'] as int? ?? 540;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: start ~/ 60, minute: start % 60),
    );
    if (picked == null) return;
    final length = _length;
    final from = picked.hour * 60 + picked.minute;
    setState(() {
      _d['start_minute'] = from;
      if (length != null) _d['end_minute'] = (from + length).clamp(from + 1, 1439);
    });
  }

  void _setLength(int? minutes) => setState(() {
    final start = _d['start_minute'] as int? ?? 540;
    _d['end_minute'] = minutes == null ? null : (start + minutes).clamp(start + 1, 1439);
  });

  void _save() {
    final changes = <String, Object?>{};
    if (_hasText) {
      final value = _text.text.trim();
      if (value.isEmpty) return;
      changes[_textKey] = value;
    }
    for (final key in ['scheduled_date', 'start_minute', 'end_minute', 'priority']) {
      if (_d.containsKey(key)) changes[key] = _d[key];
    }
    Navigator.of(context).pop(changes);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        key: const Key('ai-editor'),
        shrinkWrap: true,
        padding: const EdgeInsets.all(AppSpacing.xl),
        children: [
          Text(l10n.aiRecEditorTitle, style: text.titleLarge),
          AppSpacing.gapLg,
          if (_hasText) ...[
            LifeTextField(
              key: const Key('ai-editor-text'),
              label: _type == 'create_memory' ? l10n.aiMemoryEdit : l10n.aiRecTitleField,
              controller: _text,
              maxLength: _type == 'create_memory' ? 500 : 120,
            ),
            AppSpacing.gapMd,
          ],
          if (_scheduled) ...[
            LifePickerField(
              key: const Key('ai-editor-date'),
              label: l10n.aiRecDate,
              value: _date(context, _d['scheduled_date']),
              icon: Icons.event_outlined,
              onTap: _pickDate,
            ),
            AppSpacing.gapMd,
            LifePickerField(
              key: const Key('ai-editor-time'),
              label: l10n.aiRecTime,
              value: _time(context, _d['start_minute'], null),
              icon: Icons.schedule,
              onTap: _pickTime,
            ),
            AppSpacing.gapMd,
            Text(l10n.aiRecDuration, style: text.labelLarge),
            AppSpacing.gapSm,
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final m in _durations)
                  ChoiceChip(
                    key: Key('ai-editor-duration-$m'),
                    label: Text(l10n.durationMinutes('$m')),
                    selected: _length == m,
                    onSelected: (_) => _setLength(m),
                  ),
                ChoiceChip(
                  label: Text(l10n.aiRecNoEnd),
                  selected: _length == null,
                  onSelected: (_) => _setLength(null),
                ),
              ],
            ),
            AppSpacing.gapMd,
          ],
          if (_hasPriority) ...[
            Text(l10n.aiRecPriority, style: text.labelLarge),
            AppSpacing.gapSm,
            LifeSegmentedControl<String>(
              key: const Key('ai-editor-priority'),
              options: [
                LifeSegmentOption(value: 'low', label: l10n.priorityLow),
                LifeSegmentOption(value: 'medium', label: l10n.priorityMedium),
                LifeSegmentOption(value: 'high', label: l10n.priorityHigh),
              ],
              selected: '${_d['priority'] ?? 'medium'}',
              onChanged: (v) => setState(() => _d['priority'] = v),
            ),
            AppSpacing.gapMd,
          ],
          AppSpacing.gapMd,
          LifePrimaryButton(key: const Key('ai-editor-save'), label: l10n.save, onPressed: _save),
        ],
      ),
    );
  }
}

/// What happened after applying: per-item success or failure, never blurred together.
class AiActionResult extends StatelessWidget {
  const AiActionResult({super.key, required this.results, required this.proposals});

  final List<AiBatchResult> results;
  final List<AiProposal> proposals;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final byId = {for (final p in proposals) p.id: p};
    final ok = results.where((r) => r.ok).length;
    return LifeCard(
      key: const Key('ai-action-result'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.aiRecResultSummary('$ok', '${results.length - ok}'), style: text.titleSmall),
          for (final r in results)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    r.ok ? Icons.check_circle_outline : Icons.error_outline,
                    size: AppSizes.iconMd,
                  ),
                  AppSpacing.gapSm,
                  Expanded(
                    child: Text(
                      '${byId[r.id] == null ? '' : recommendationTitle(byId[r.id]!)} · '
                      '${r.ok ? l10n.aiProposalApplied : l10n.aiRecNotApplied}',
                      style: text.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One AI suggestion: what would change and why, the old and new values, problems found and
/// free alternatives, and Apply / Edit / Decline. Nothing changes until Apply succeeds.
class AiRecommendationCard extends ConsumerStatefulWidget {
  const AiRecommendationCard({
    super.key,
    required this.proposal,
    this.onChanged,
    this.selected,
    this.onSelected,
  });

  final AiProposal proposal;
  final ValueChanged<AiProposal>? onChanged;

  /// Selection for "Apply selected" (null hides the checkbox).
  final bool? selected;
  final ValueChanged<bool>? onSelected;

  @override
  ConsumerState<AiRecommendationCard> createState() => _AiRecommendationCardState();
}

class _AiRecommendationCardState extends ConsumerState<AiRecommendationCard> {
  late AiProposal _p = widget.proposal;
  var _busy = false;
  String? _note;

  /// Kept across retries of the same tap so a lost response can never apply twice.
  String? _key;

  @override
  void didUpdateWidget(AiRecommendationCard old) {
    super.didUpdateWidget(old);
    if (widget.proposal.id != _p.id ||
        widget.proposal.revision != _p.revision ||
        widget.proposal.status != _p.status) {
      _p = widget.proposal;
    }
  }

  void _set(AiProposal p) {
    if (p.revision != _p.revision) _key = null;
    setState(() => _p = p);
    widget.onChanged?.call(p);
  }

  Future<void> _run(Future<AiProposal> Function(AiProposalActions a) step) async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final next = await step(ref.read(aiProposalActionsProvider));
      if (!mounted) return;
      if (next.executed && !_p.executed) _key = null;
      _set(next);
    } on Object catch (e) {
      if (!mounted) return;
      final code = e is ApiException ? e.code : null;
      if (code == 'proposal_expired') {
        _set(_p.withStatus('expired'));
      } else if (code == 'undo_conflict') {
        setState(() => _note = l10n.aiRecUndoConflict);
      } else if (code == 'proposal_revision_mismatch') {
        setState(() => _note = l10n.aiRecChanged);
      } else {
        final kind = aiErrorKind(e);
        setState(() => _note = kind == AiErrorKind.offline ? l10n.aiRecNotAppliedOffline : null);
        if (kind != AiErrorKind.offline) LifeSnackbar.show(context, aiErrorText(l10n, kind));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() => _run((a) => a.apply(_p, idempotencyKey: _key ??= newUuid()));

  Future<void> _edit([AiSlot? slot]) async {
    final changes = slot != null
        ? <String, Object?>{'start_minute': slot.start, 'end_minute': slot.end}
        : await showAiActionEditor(context, _p);
    if (changes == null || !mounted) return;
    await _run((a) => a.edit(_p, changes));
  }

  Future<void> _undo() async {
    final l10n = AppLocalizations.of(context);
    final entities = (_p.result?['entities'] as List<Object?>?)?.length ?? 1;
    // Reversing several items (a goal with milestones) or an edit is asked for explicitly.
    if (entities > 1 || _p.actionType != 'create_task') {
      final ok = await LifeConfirmationDialog.show(
        context,
        title: l10n.aiRecUndoTitle,
        message: l10n.aiRecUndoBody,
        confirmLabel: l10n.aiRecUndo,
        cancelLabel: l10n.cancel,
      );
      if (!ok || !mounted) return;
    }
    await _run((a) => a.undo(_p));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final p = _p;
    final status = switch (p.status) {
      'executed' when p.undone => (l10n.aiRecUndone, LifeTone.neutral),
      'executed' => (l10n.aiProposalApplied, LifeTone.success),
      'rejected' => (l10n.aiProposalDeclined, LifeTone.neutral),
      'expired' => (l10n.aiProposalExpired, LifeTone.neutral),
      'conflict' => (l10n.aiRecNeedsAttention, LifeTone.warning),
      'failed' => (l10n.aiProposalFailed, LifeTone.warning),
      _ when p.edited => (l10n.aiRecEdited, LifeTone.accent),
      _ => null,
    };
    final selectable = widget.onSelected != null && p.open;
    return LifeCard(
      key: Key('proposal-${p.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (selectable)
                Checkbox(
                  key: Key('proposal-select-${p.id}'),
                  value: widget.selected ?? false,
                  onChanged: _busy ? null : (v) => widget.onSelected!(v ?? false),
                  semanticLabel: l10n.aiRecSelect,
                )
              else
                const Icon(Icons.auto_awesome, size: AppSizes.iconMd),
              AppSpacing.gapSm,
              // Wraps under large text on narrow phones instead of overflowing.
              Expanded(
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(aiActionLabel(l10n, p.actionType), style: text.labelLarge),
                    if (status != null) LifeBadge(label: status.$1, tone: status.$2),
                  ],
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          Text(recommendationTitle(p), style: text.titleMedium),
          if (p.summary != recommendationTitle(p)) ...[
            AppSpacing.gapXs,
            Text(p.summary, style: text.bodyMedium),
          ],
          if (p.explanation != null) ...[
            AppSpacing.gapSm,
            Text(l10n.aiRecWhy(p.explanation!), style: text.bodySmall),
          ],
          if (p.evidence.isNotEmpty) ...[
            AppSpacing.gapXs,
            Text(l10n.aiRecEvidence, style: text.labelMedium),
            for (final e in p.evidence) Text('• $e', style: text.bodySmall),
          ],
          AppSpacing.gapSm,
          AiActionPreview(proposal: p),
          if (p.open)
            for (final issue in p.issues) ...[
              AppSpacing.gapSm,
              LifeNotice(icon: Icons.warning_amber_outlined, message: _issueText(l10n, issue)),
            ],
          if (p.open && p.alternatives.isNotEmpty) ...[
            AppSpacing.gapSm,
            Text(l10n.aiRecAlternatives, style: text.labelMedium),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final slot in p.alternatives)
                  ActionChip(
                    key: Key('proposal-slot-${p.id}-${slot.start}'),
                    label: Text(_time(context, slot.start, slot.end)),
                    onPressed: _busy ? null : () => _edit(slot),
                  ),
              ],
            ),
          ],
          if (_note != null) ...[
            AppSpacing.gapSm,
            Text(_note!, key: Key('proposal-note-${p.id}'), style: text.bodySmall),
          ],
          if (p.open) ...[
            AppSpacing.gapMd,
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                FilledButton.icon(
                  key: Key('proposal-apply-${p.id}'),
                  onPressed: _busy ? null : _apply,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check),
                  label: Text(l10n.aiProposalApply),
                ),
                OutlinedButton.icon(
                  key: Key('proposal-edit-${p.id}'),
                  onPressed: _busy ? null : _edit,
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(l10n.aiRecEdit),
                ),
                TextButton(
                  key: Key('proposal-decline-${p.id}'),
                  onPressed: _busy ? null : () => _run((a) => a.reject(_p)),
                  child: Text(l10n.aiProposalDecline),
                ),
              ],
            ),
          ],
          if (p.executed && p.canUndo) ...[
            AppSpacing.gapSm,
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: Key('proposal-undo-${p.id}'),
                onPressed: _busy ? null : _undo,
                icon: const Icon(Icons.undo),
                label: Text(l10n.aiRecUndo),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A group of suggestions with per-item decisions and "Apply selected" for the chosen ones.
class AiActionSelection extends ConsumerStatefulWidget {
  const AiActionSelection({super.key, required this.proposals, this.onChanged});

  final List<AiProposal> proposals;
  final ValueChanged<AiProposal>? onChanged;

  @override
  ConsumerState<AiActionSelection> createState() => _AiActionSelectionState();
}

class _AiActionSelectionState extends ConsumerState<AiActionSelection> {
  late List<AiProposal> _items = [...widget.proposals];
  final _selected = <String>{};
  List<AiBatchResult>? _results;
  var _busy = false;
  String? _key;

  @override
  void didUpdateWidget(AiActionSelection old) {
    super.didUpdateWidget(old);
    if (widget.proposals != old.proposals) _items = [...widget.proposals];
  }

  void _replace(AiProposal p) {
    setState(() => _items = [for (final x in _items) x.id == p.id ? p : x]);
    if (!p.open) _selected.remove(p.id);
    widget.onChanged?.call(p);
  }

  Future<void> _applySelected() async {
    final l10n = AppLocalizations.of(context);
    final chosen = [
      for (final p in _items)
        if (_selected.contains(p.id) && p.open) p,
    ];
    if (chosen.isEmpty) return;
    final ok = await LifeConfirmationDialog.show(
      context,
      title: l10n.aiRecConfirmTitle(chosen.length),
      message: [for (final p in chosen) '• ${recommendationTitle(p)}'].join('\n'),
      confirmLabel: l10n.aiProposalApply,
      cancelLabel: l10n.cancel,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final results = await ref
          .read(aiProposalActionsProvider)
          .applyAll(chosen, idempotencyKey: _key ??= newUuid());
      if (!mounted) return;
      _key = null;
      for (final r in results) {
        if (r.proposal != null) _replace(r.proposal!);
      }
      setState(() => _results = results);
    } on Object catch (e) {
      if (mounted) {
        final kind = aiErrorKind(e);
        LifeSnackbar.show(
          context,
          kind == AiErrorKind.offline ? l10n.aiRecNotAppliedOffline : aiErrorText(l10n, kind),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final open = _items.where((p) => p.open).length;
    final multi = open > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in _items) ...[
          AiRecommendationCard(
            key: ValueKey('rec-${p.id}'),
            proposal: p,
            onChanged: _replace,
            selected: multi ? _selected.contains(p.id) : null,
            onSelected: multi
                ? (v) => setState(() => v ? _selected.add(p.id) : _selected.remove(p.id))
                : null,
          ),
          AppSpacing.gapMd,
        ],
        if (multi)
          LifePrimaryButton(
            key: const Key('ai-apply-selected'),
            label: l10n.aiRecApplySelected(_selected.length),
            loading: _busy,
            onPressed: _selected.isEmpty || _busy ? null : _applySelected,
          ),
        if (_results != null) ...[
          AppSpacing.gapMd,
          AiActionResult(results: _results!, proposals: _items),
        ],
      ],
    );
  }
}

/// Suggestions from a plan or goal breakdown, reviewed before anything changes.
class AiPlanPreview extends StatelessWidget {
  const AiPlanPreview({
    super.key,
    required this.title,
    required this.summary,
    required this.proposals,
    this.rejectedCount = 0,
    this.controller,
  });

  final String title;
  final String summary;
  final List<AiProposal> proposals;
  final int rejectedCount;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return ListView(
      key: const Key('ai-plan-preview'),
      controller: controller,
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        Text(title, style: text.titleLarge),
        if (summary.isNotEmpty) ...[AppSpacing.gapSm, Text(summary, style: text.bodyMedium)],
        AppSpacing.gapSm,
        Text(l10n.aiProposalsNote, style: text.bodySmall),
        if (rejectedCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(l10n.aiPlanRejected(rejectedCount), style: text.bodySmall),
          ),
        AppSpacing.gapLg,
        if (proposals.isEmpty)
          Text(l10n.aiNoProposals, style: text.bodyMedium)
        else
          AiActionSelection(proposals: proposals),
      ],
    );
  }
}

/// Shows suggestions (plan, goal breakdown, waiting suggestions) in a sheet.
Future<void> showAiProposalsSheet(
  BuildContext context, {
  required String title,
  required String summary,
  required List<AiProposal> proposals,
  int rejectedCount = 0,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.85,
    builder: (context, scroll) => AiPlanPreview(
      title: title,
      summary: summary,
      proposals: proposals,
      rejectedCount: rejectedCount,
      controller: scroll,
    ),
  ),
);

/// Today: suggestions saved on the server that still wait for a decision. They are checked
/// again before anything is applied, so ones made before going offline stay safe to review.
class AiPendingSuggestionsCard extends ConsumerWidget {
  const AiPendingSuggestionsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(aiPendingActionsProvider).valueOrNull ?? const <AiProposal>[];
    if (pending.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: LifeCard(
        key: const Key('ai-pending'),
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_outlined, size: AppSizes.iconLg),
            AppSpacing.gapMd,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.aiPendingTitle, style: text.titleSmall),
                  Text(l10n.aiPendingBody(pending.length), style: text.bodySmall),
                ],
              ),
            ),
            TextButton(
              key: const Key('ai-pending-open'),
              onPressed: () async {
                await showAiProposalsSheet(
                  context,
                  title: l10n.aiPendingTitle,
                  summary: '',
                  proposals: pending,
                );
                ref.invalidate(aiPendingActionsProvider);
              },
              child: Text(l10n.aiPendingReview),
            ),
          ],
        ),
      ),
    );
  }
}
