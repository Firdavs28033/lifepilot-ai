import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../ai/ai.dart';
import '../application/coach_controller.dart';
import '../domain/ai_coach_service.dart';

/// Conversational UI for the AI coach.
///
/// AI needs an account, a configured server and the user's opt-in; until then the screen
/// says why it is unavailable and the composer stays disabled. Replies come only from the
/// server's AI gateway: nothing here is simulated.
class CoachScreen extends ConsumerStatefulWidget {
  const CoachScreen({super.key});

  @override
  ConsumerState<CoachScreen> createState() => _CoachScreenState();
}

class _CoachScreenState extends ConsumerState<CoachScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = preset ?? _input.text;
    if (text.trim().isEmpty) return;
    _input.clear();
    final code = Localizations.localeOf(context).languageCode;
    await ref
        .read(coachControllerProvider.notifier)
        .send(text, language: const {'en', 'uz', 'ru'}.contains(code) ? code : 'en');
    if (!mounted || !_scroll.hasClients) return;
    final target = _scroll.position.maxScrollExtent;
    final duration = AppMotion.duration(context, AppMotion.medium);
    if (duration == Duration.zero) {
      _scroll.jumpTo(target);
    } else {
      await _scroll.animateTo(target, duration: duration, curve: AppMotion.standard);
    }
  }

  void _retry() {
    final unsent = ref.read(coachControllerProvider).unsent;
    if (unsent != null) _send(unsent);
  }

  void _showError(Object error) {
    if (!mounted) return;
    LifeSnackbar.show(context, aiErrorText(AppLocalizations.of(context), aiErrorKind(error)));
  }

  Future<void> _history() async {
    final l10n = AppLocalizations.of(context);
    final service = ref.read(aiCoachServiceProvider);
    final controller = ref.read(coachControllerProvider.notifier);
    final List<AiConversation> list;
    try {
      list = await service.conversations();
    } on Object catch (e) {
      _showError(e);
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (sheet, scroll) => ListView(
          key: const Key('coach-history-sheet'),
          controller: scroll,
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Text(l10n.coachHistoryTitle, style: Theme.of(sheet).textTheme.titleLarge),
            AppSpacing.gapSm,
            if (list.isEmpty) Text(l10n.coachHistoryEmpty),
            for (final c in list)
              ListTile(
                key: Key('conversation-${c.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(LifeFormat.shortDate(sheet, c.updatedAt)),
                onTap: () {
                  Navigator.of(sheet).pop();
                  controller.open(c.id).catchError(_showError);
                },
                trailing: IconButton(
                  key: Key('conversation-delete-${c.id}'),
                  tooltip: l10n.coachDeleteConversation,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    Navigator.of(sheet).pop();
                    try {
                      await service.deleteConversation(c.id);
                      if (ref.read(coachControllerProvider).conversationId == c.id) {
                        controller.newConversation();
                      }
                    } on Object catch (e) {
                      _showError(e);
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(coachControllerProvider);
    final access = ref.watch(aiAccessProvider);
    final available = access.ready;
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    final controller = ref.read(coachControllerProvider.notifier);

    final Widget body;
    if (!available) {
      body = LifeScrollBody(
        children: [
          AiUnavailableNotice(
            key: const Key('coach-unavailable'),
            availability: access.availability,
            onAction: switch (access.availability) {
              AiAvailability.signedOut => () => context.push(AppRoutes.account),
              AiAvailability.needsConsent => () => context.push(AppRoutes.aiConsent),
              AiAvailability.offline => () => ref.read(aiAccessProvider.notifier).refresh(),
              _ => null,
            },
          ),
        ],
      );
    } else if (state.messages.isEmpty && !state.sending && state.error == null) {
      body = _Suggestions(onPrompt: _send);
    } else {
      body = ListView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
        children: [
          for (final m in state.messages) ...[
            _Bubble(message: m),
            if (state.proposals[m.id]?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: AiActionSelection(
                  proposals: state.proposals[m.id]!,
                  onChanged: (u) => controller.updateProposal(m.id, u),
                ),
              ),
          ],
          if (state.sending)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Row(
                children: [
                  const LifeLoadingState(compact: true),
                  AppSpacing.gapSm,
                  Expanded(child: Text(l10n.coachWaiting, style: text.bodySmall)),
                  TextButton(
                    key: const Key('coach-stop'),
                    onPressed: controller.stop,
                    child: Text(l10n.coachStop),
                  ),
                ],
              ),
            ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LifeNotice(
                    key: const Key('coach-error'),
                    icon: Icons.error_outline,
                    message: aiErrorText(l10n, state.error!),
                  ),
                  if (state.unsent != null)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        key: const Key('coach-retry'),
                        onPressed: _retry,
                        child: Text(l10n.accountRetry),
                      ),
                    ),
                ],
              ),
            ),
          if (state.messages.any((m) => !m.fromUser && !m.safety))
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Text(l10n.aiGeneratedLabel, style: text.labelSmall),
            ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: AppSpacing.lg,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: Icon(Icons.auto_awesome, size: AppSizes.iconMd, color: colors.accent),
            ),
            AppSpacing.gapMd,
            Expanded(
              child: Text(
                l10n.coachIdentity,
                style: text.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          if (available) ...[
            IconButton(
              key: const Key('coach-history'),
              tooltip: l10n.coachHistoryTitle,
              icon: const Icon(Icons.history),
              onPressed: _history,
            ),
            IconButton(
              key: const Key('coach-new'),
              tooltip: l10n.coachNewConversation,
              icon: const Icon(Icons.add_comment_outlined),
              onPressed: state.messages.isEmpty ? null : controller.newConversation,
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          Expanded(child: body),
          _Composer(
            controller: _input,
            enabled: available && !state.sending,
            onSend: () => _send(),
          ),
        ],
      ),
    );
  }
}

/// Suggested prompts for an empty conversation when the coach is connected.
class _Suggestions extends StatelessWidget {
  const _Suggestions({required this.onPrompt});

  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prompts = [
      l10n.coachPromptPlanDay,
      l10n.coachPromptProductivity,
      l10n.coachPromptFocus,
      l10n.coachPromptGoals,
      l10n.coachPromptHabits,
    ];
    return LifeScrollBody(
      bottomPadding: AppSpacing.xl,
      children: [
        LifeEmptyState(
          icon: Icons.auto_awesome_outlined,
          title: l10n.coachIntroTitle,
          message: l10n.coachIntroBody,
        ),
        Text(l10n.coachSuggestionsTitle, style: Theme.of(context).textTheme.labelLarge),
        AppSpacing.gapSm,
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final p in prompts) ActionChip(label: Text(p), onPressed: () => onPrompt(p)),
          ],
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final AiChatMessage message;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    final mine = message.fromUser;
    const big = Radius.circular(AppRadius.lg);
    const small = Radius.circular(AppRadius.sm / 2);
    return Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: LifeEntrance(
        child: Semantics(
          label: mine ? l10n.coachYou : l10n.coachIdentity,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Column(
                crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.md,
                    ),
                    decoration: BoxDecoration(
                      color: mine ? scheme.primary : colors.surface,
                      border: mine ? null : Border.all(color: colors.border),
                      borderRadius: BorderRadiusDirectional.only(
                        topStart: big,
                        topEnd: big,
                        bottomStart: mine ? big : small,
                        bottomEnd: mine ? small : big,
                      ),
                    ),
                    // User-authored text is shown exactly as written (never translated).
                    child: Text(
                      message.text,
                      style: text.bodyLarge?.copyWith(
                        color: mine ? scheme.onPrimary : colors.textPrimary,
                      ),
                    ),
                  ),
                  if (message.safety) ...[
                    AppSpacing.gapXs,
                    Text(l10n.coachSafetyLabel, style: text.labelSmall),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Message composer. Disabled (with an explanatory hint) while the coach is
/// not connected, so it never invites input that cannot be handled.
class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.enabled, required this.onSend});

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = LifeColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              key: const Key('coach-voice'),
              tooltip: l10n.coachVoice,
              icon: const Icon(Icons.mic_none),
              onPressed: enabled
                  ? () => showLifeNotAvailableSheet(
                      context,
                      icon: Icons.mic_none,
                      title: l10n.notAvailableTitle,
                      message: l10n.coachVoiceUnavailable,
                      closeLabel: l10n.close,
                    )
                  : null,
            ),
            AppSpacing.gapXs,
            Expanded(
              child: TextField(
                key: const Key('coach-input'),
                controller: controller,
                enabled: enabled,
                minLines: 1,
                maxLines: 4,
                maxLength: coachMaxLength,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(
                  hintText: enabled ? l10n.coachComposerHint : l10n.coachComposerDisabled,
                  hintMaxLines: 2,
                  counterText: '',
                  isDense: true,
                  filled: true,
                  fillColor: colors.surfaceMuted,
                  border: const OutlineInputBorder(
                    borderRadius: AppRadius.xlAll,
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: const OutlineInputBorder(
                    borderRadius: AppRadius.xlAll,
                    borderSide: BorderSide.none,
                  ),
                  disabledBorder: const OutlineInputBorder(
                    borderRadius: AppRadius.xlAll,
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            AppSpacing.gapSm,
            IconButton.filled(
              key: const Key('coach-send'),
              tooltip: l10n.coachSend,
              icon: const Icon(Icons.arrow_upward),
              onPressed: enabled ? onSend : null,
            ),
          ],
        ),
      ),
    );
  }
}
