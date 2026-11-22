import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/ai_controller.dart';
import '../data/ai_api.dart';
import '../domain/ai_models.dart';
import 'ai_widgets.dart';
import 'recommendation_widgets.dart';

String _lang(BuildContext context) {
  final code = Localizations.localeOf(context).languageCode;
  return const {'en', 'uz', 'ru'}.contains(code) ? code : 'en';
}

String reviewTypeLabel(AppLocalizations l10n, String type) => switch (type) {
  'morning' => l10n.aiReviewMorning,
  'midday' => l10n.aiReviewMidday,
  'weekly' => l10n.aiReviewWeekly,
  'monthly' => l10n.aiReviewMonthly,
  _ => l10n.aiReviewDaily,
};

final aiReviewHistoryProvider = FutureProvider.autoDispose<List<AiReview>>(
  (ref) => ref.watch(aiApiProvider).reviews(),
);

/// Facts computed by the server's deterministic analytics (never by the AI) for a review.
List<String> reviewFacts(AppLocalizations l10n, Map<String, dynamic> snapshot) {
  Map<String, dynamic> part(String key) => snapshot[key] as Map<String, dynamic>? ?? const {};
  int n(Map<String, dynamic> m, String key) => m[key] as int? ?? 0;
  final tasks = part('tasks'), habits = part('habits'), goals = part('goals');
  return [
    if (n(tasks, 'planned') == 0)
      l10n.aiFactNoTasks
    else
      l10n.aiFactTasks('${n(tasks, 'completed')}', '${n(tasks, 'planned')}'),
    if (n(tasks, 'high_priority_planned') > 0)
      l10n.aiFactHighPriority(
        '${n(tasks, 'high_priority_completed')}',
        '${n(tasks, 'high_priority_planned')}',
      ),
    if (n(habits, 'scheduled') > 0)
      l10n.aiFactHabits(
        '${n(habits, 'done')}',
        '${n(habits, 'scheduled')}',
        '${n(habits, 'unrecorded')}',
      ),
    if (n(goals, 'active') > 0)
      l10n.aiFactGoals('${n(goals, 'active')}', '${n(goals, 'milestones_completed_in_period')}'),
  ];
}

/// Insights: generate and browse reviews.
class AiReviewsSection extends ConsumerStatefulWidget {
  const AiReviewsSection({super.key});

  @override
  ConsumerState<AiReviewsSection> createState() => _AiReviewsSectionState();
}

class _AiReviewsSectionState extends ConsumerState<AiReviewsSection> {
  String? _busy;

  Future<void> _generate(String type) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = type);
    try {
      final review = await ref
          .read(aiApiProvider)
          .generateReview(type: type, language: _lang(context), timezone: aiTimezone());
      ref.invalidate(aiReviewHistoryProvider);
      if (mounted) await context.push(AppRoutes.aiReview, extra: review);
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final access = ref.watch(aiAccessProvider);
    if (access.availability == AiAvailability.signedOut) {
      return LifeCard(
        key: const Key('ai-reviews-signed-out'),
        child: Text(l10n.aiReviewsNeedAccount, style: text.bodyMedium),
      );
    }
    final history = ref.watch(aiReviewHistoryProvider).valueOrNull ?? const [];
    return LifeCard(
      key: const Key('ai-reviews'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.aiReviewsTitle, style: text.titleMedium),
          AppSpacing.gapXs,
          Text(access.ready ? l10n.aiReviewsBody : l10n.aiReviewsFactsOnly, style: text.bodySmall),
          AppSpacing.gapMd,
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final type in ['daily', 'weekly', 'monthly'])
                OutlinedButton(
                  key: Key('ai-review-$type'),
                  onPressed: _busy == null ? () => _generate(type) : null,
                  child: _busy == type
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(reviewTypeLabel(l10n, type)),
                ),
            ],
          ),
          if (history.isNotEmpty) ...[
            AppSpacing.gapMd,
            Text(l10n.aiReviewHistory, style: text.labelLarge),
            for (final r in history.take(5))
              ListTile(
                key: Key('ai-review-item-${r.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(reviewTypeLabel(l10n, r.type)),
                subtitle: Text(LifeFormat.shortDate(context, r.periodStart)),
                trailing: r.generated
                    ? const Icon(Icons.auto_awesome, size: AppSizes.iconMd)
                    : null,
                onTap: () => context.push(AppRoutes.aiReview, extra: r),
              ),
          ],
        ],
      ),
    );
  }
}

class AiReviewScreen extends ConsumerStatefulWidget {
  const AiReviewScreen({super.key, required this.review});

  final AiReview review;

  @override
  ConsumerState<AiReviewScreen> createState() => _AiReviewScreenState();
}

class _AiReviewScreenState extends ConsumerState<AiReviewScreen> {
  late AiReview _review = widget.review;
  var _busy = false;

  Future<void> _regenerate() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final r = await ref
          .read(aiApiProvider)
          .generateReview(
            type: _review.type,
            language: _lang(context),
            timezone: aiTimezone(),
            force: true,
          );
      ref.invalidate(aiReviewHistoryProvider);
      if (mounted) setState(() => _review = r);
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final r = _review;
    Widget section(String title, List<String> items) => items.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                AppSpacing.gapXs,
                for (final i in items)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text('• $i', style: text.bodyMedium),
                  ),
              ],
            ),
          );
    return Scaffold(
      appBar: AppBar(
        title: Text(reviewTypeLabel(l10n, r.type)),
        actions: [
          IconButton(
            key: const Key('ai-review-regenerate'),
            tooltip: l10n.aiReviewRegenerate,
            onPressed: _busy ? null : _regenerate,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LifeScrollBody(
        children: [
          Text(
            r.periodStart == r.periodEnd
                ? LifeFormat.fullDate(context, r.periodStart)
                : '${LifeFormat.shortDate(context, r.periodStart)} – ${LifeFormat.shortDate(context, r.periodEnd)}',
            style: text.bodySmall,
          ),
          AppSpacing.gapMd,
          if (!r.generated)
            LifeNotice(icon: Icons.calculate_outlined, message: l10n.aiReviewFactsOnly),
          if (r.summary != null) ...[
            AppSpacing.gapMd,
            Text(r.summary!, key: const Key('ai-review-summary'), style: text.bodyLarge),
          ],
          section(l10n.aiReviewFacts, reviewFacts(l10n, r.snapshot)),
          section(l10n.aiReviewCompleted, r.section('completed')),
          section(l10n.aiReviewRemaining, r.section('remaining')),
          section(l10n.aiReviewHabits, r.section('habits')),
          section(l10n.aiReviewGoals, r.section('goals')),
          section(l10n.aiReviewAchievements, r.section('achievements')),
          section(l10n.aiReviewImprovements, r.section('improvements')),
          section(l10n.aiReviewMissing, r.section('missing_information')),
          section(l10n.aiReviewPriorities, r.section('priorities')),
          section(l10n.aiReviewQuestions, r.section('reflection_questions')),
          if (r.generated) ...[
            AppSpacing.gapMd,
            Text(l10n.aiGeneratedLabel, style: text.bodySmall),
          ],
          if (r.proposals.isNotEmpty) ...[
            AppSpacing.gapMd,
            AiActionSelection(proposals: r.proposals),
          ],
        ],
      ),
    );
  }
}

/// Today: on-demand morning briefing (no automatic schedule changes).
class MorningBriefingCard extends ConsumerStatefulWidget {
  const MorningBriefingCard({super.key});

  @override
  ConsumerState<MorningBriefingCard> createState() => _MorningBriefingCardState();
}

class _MorningBriefingCardState extends ConsumerState<MorningBriefingCard> {
  AiReview? _briefing;
  var _busy = false;

  Future<void> _load() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final r = await ref
          .read(aiApiProvider)
          .generateReview(type: 'morning', language: _lang(context), timezone: aiTimezone());
      if (mounted) setState(() => _briefing = r);
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(aiAccessProvider);
    if (!access.ready) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final b = _briefing;
    return LifeCard(
      key: const Key('ai-briefing'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.wb_sunny_outlined, size: AppSizes.iconLg),
              AppSpacing.gapSm,
              Expanded(child: Text(l10n.aiBriefingTitle, style: text.titleMedium)),
            ],
          ),
          AppSpacing.gapSm,
          if (b == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                key: const Key('ai-briefing-load'),
                onPressed: _busy ? null : _load,
                child: Text(_busy ? l10n.coachWaiting : l10n.aiBriefingLoad),
              ),
            )
          else ...[
            Text(b.summary ?? reviewFacts(l10n, b.snapshot).join('\n'), style: text.bodyMedium),
            if (!b.generated)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(l10n.aiReviewFactsOnly, style: text.bodySmall),
              ),
            for (final p in b.section('priorities'))
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text('• $p', style: text.bodySmall),
              ),
            if (b.proposals.isNotEmpty)
              TextButton(
                onPressed: () => context.push(AppRoutes.aiReview, extra: b),
                child: Text(l10n.aiBriefingSuggestions(b.proposals.length)),
              ),
          ],
        ],
      ),
    );
  }
}

/// Planner / goals entry points: ask for a plan or a breakdown, then review suggestions.
Future<void> requestAiPlan(BuildContext context, WidgetRef ref, DateTime day) async {
  final l10n = AppLocalizations.of(context);
  final from = await showTimePicker(
    context: context,
    initialTime: const TimeOfDay(hour: 9, minute: 0),
    helpText: l10n.aiPlanFrom,
  );
  if (from == null || !context.mounted) return;
  final to = await showTimePicker(
    context: context,
    initialTime: const TimeOfDay(hour: 18, minute: 0),
    helpText: l10n.aiPlanTo,
  );
  if (to == null || !context.mounted) return;
  final start = from.hour * 60 + from.minute, end = to.hour * 60 + to.minute;
  if (end <= start) {
    LifeSnackbar.show(context, l10n.aiPlanInvalidHours);
    return;
  }
  try {
    final plan = await ref
        .read(aiApiProvider)
        .plan(day: day, availableFrom: start, availableTo: end, language: _lang(context));
    if (!context.mounted) return;
    await showAiProposalsSheet(
      context,
      title: l10n.aiPlanTitle,
      summary: plan.summary,
      proposals: plan.proposals,
      rejectedCount: plan.rejectedCount,
    );
  } on Object catch (e) {
    if (context.mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
  }
}

Future<void> requestGoalBreakdown(BuildContext context, WidgetRef ref, String goalId) async {
  final l10n = AppLocalizations.of(context);
  try {
    final plan = await ref
        .read(aiApiProvider)
        .decomposeGoal(goalId: goalId, language: _lang(context));
    if (!context.mounted) return;
    await showAiProposalsSheet(
      context,
      title: l10n.aiGoalBreakdownTitle,
      summary: plan.summary,
      proposals: plan.proposals,
    );
  } on Object catch (e) {
    if (context.mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
  }
}
