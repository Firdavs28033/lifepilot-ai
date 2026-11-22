import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/ai_controller.dart';
import '../domain/ai_models.dart';

String aiErrorText(AppLocalizations l10n, AiErrorKind kind) => switch (kind) {
  AiErrorKind.offline => l10n.aiErrorOffline,
  AiErrorKind.unavailable => l10n.aiErrorUnavailable,
  AiErrorKind.consent => l10n.aiErrorConsent,
  AiErrorKind.quota => l10n.aiErrorQuota,
  AiErrorKind.busy => l10n.aiErrorBusy,
  AiErrorKind.failed => l10n.aiErrorFailed,
};

String aiActionLabel(AppLocalizations l10n, String type) => switch (type) {
  'create_task' => l10n.aiActionCreateTask,
  'update_task' => l10n.aiActionUpdateTask,
  'reschedule_task' => l10n.aiActionRescheduleTask,
  'create_goal' => l10n.aiActionCreateGoal,
  'create_milestone' => l10n.aiActionCreateMilestone,
  'create_habit' => l10n.aiActionCreateHabit,
  'create_memory' => l10n.aiActionCreateMemory,
  _ => type,
};

String _minutes(Object? m) {
  if (m is! int) return '';
  return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

/// The key facts of a proposal, in plain words (never raw JSON).
List<String> proposalDetails(AiProposal p) {
  final d = p.payload;
  final out = <String>[];
  for (final key in ['title', 'content']) {
    if (d[key] is String) out.add(d[key] as String);
  }
  if (d['scheduled_date'] is String) {
    final time = d['start_minute'] == null
        ? ''
        : ' ${_minutes(d['start_minute'])}${d['end_minute'] == null ? '' : '–${_minutes(d['end_minute'])}'}';
    out.add('${d['scheduled_date']}$time');
  }
  if (d['milestones'] is List && (d['milestones'] as List).isNotEmpty) {
    out.addAll([for (final m in d['milestones'] as List) '• $m']);
  }
  return out;
}

/// An AI suggestion the user can accept or decline. Nothing changes until "Apply".
class AiProposalCard extends ConsumerStatefulWidget {
  const AiProposalCard({super.key, required this.proposal, this.onChanged});

  final AiProposal proposal;
  final ValueChanged<AiProposal>? onChanged;

  @override
  ConsumerState<AiProposalCard> createState() => _AiProposalCardState();
}

class _AiProposalCardState extends ConsumerState<AiProposalCard> {
  late AiProposal _p = widget.proposal;
  var _busy = false;

  Future<void> _act(bool accept) async {
    final l10n = AppLocalizations.of(context);
    final actions = ref.read(aiProposalActionsProvider);
    setState(() => _busy = true);
    try {
      final updated = accept ? await actions.confirm(_p) : await actions.reject(_p);
      if (!mounted) return;
      setState(() => _p = updated);
      widget.onChanged?.call(updated);
    } on Object catch (e) {
      if (e is ApiException && e.code == 'proposal_expired' && mounted) {
        final expired = _p.withStatus('expired');
        setState(() => _p = expired);
        widget.onChanged?.call(expired);
        return;
      }
      if (mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final status = switch (_p.status) {
      'confirmed' => (l10n.aiProposalApplied, LifeTone.success),
      'rejected' => (l10n.aiProposalDeclined, LifeTone.neutral),
      'expired' => (l10n.aiProposalExpired, LifeTone.neutral),
      'failed' => (
        _p.result?['reason'] == 'stale' ? l10n.aiProposalStale : l10n.aiProposalFailed,
        LifeTone.warning,
      ),
      _ => null,
    };
    return LifeCard(
      key: Key('proposal-${_p.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: AppSizes.iconMd),
              AppSpacing.gapSm,
              Expanded(child: Text(aiActionLabel(l10n, _p.actionType), style: text.labelLarge)),
              if (status != null) LifeBadge(label: status.$1, tone: status.$2),
            ],
          ),
          AppSpacing.gapSm,
          Text(_p.summary, style: text.bodyMedium),
          for (final line in proposalDetails(_p))
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(line, style: text.bodySmall),
            ),
          if (_p.status == 'pending') ...[
            AppSpacing.gapMd,
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                FilledButton.icon(
                  key: Key('proposal-apply-${_p.id}'),
                  onPressed: _busy ? null : () => _act(true),
                  icon: const Icon(Icons.check),
                  label: Text(l10n.aiProposalApply),
                ),
                OutlinedButton(
                  key: Key('proposal-decline-${_p.id}'),
                  onPressed: _busy ? null : () => _act(false),
                  child: Text(l10n.aiProposalDecline),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Shows AI suggestions (plan, goal breakdown) for review; each must be applied explicitly.
Future<void> showAiProposalsSheet(
  BuildContext context, {
  required String title,
  required String summary,
  required List<AiProposal> proposals,
  int rejectedCount = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      final text = Theme.of(context).textTheme;
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text(title, style: text.titleLarge),
            AppSpacing.gapSm,
            Text(summary, style: text.bodyMedium),
            AppSpacing.gapSm,
            Text(l10n.aiProposalsNote, style: text.bodySmall),
            if (rejectedCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(l10n.aiPlanRejected(rejectedCount), style: text.bodySmall),
              ),
            AppSpacing.gapLg,
            if (proposals.isEmpty) Text(l10n.aiNoProposals, style: text.bodyMedium),
            for (final p in proposals) ...[AiProposalCard(proposal: p), AppSpacing.gapMd],
          ],
        ),
      );
    },
  );
}

/// Explains why AI is not available and what the user can do.
class AiUnavailableNotice extends StatelessWidget {
  const AiUnavailableNotice({super.key, required this.availability, this.onAction});

  final AiAvailability availability;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (icon, message, action) = switch (availability) {
      AiAvailability.signedOut => (
        Icons.person_outline,
        l10n.aiNeedsAccount,
        l10n.accountSignInOrCreate,
      ),
      AiAvailability.notConfigured => (Icons.cloud_off_outlined, l10n.aiNotConfigured, null),
      AiAvailability.needsConsent => (
        Icons.privacy_tip_outlined,
        l10n.aiNeedsConsent,
        l10n.aiTurnOn,
      ),
      AiAvailability.offline => (Icons.cloud_off_outlined, l10n.aiErrorOffline, l10n.accountRetry),
      _ => (Icons.hourglass_empty, l10n.coachWaiting, null),
    };
    return Column(
      key: Key('ai-unavailable-${availability.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LifeNotice(icon: icon, message: message),
        if (action != null && onAction != null) ...[
          AppSpacing.gapMd,
          LifeSecondaryButton(
            key: const Key('ai-unavailable-action'),
            label: action,
            onPressed: onAction,
          ),
        ],
      ],
    );
  }
}
