import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/coach_controller.dart';
import '../domain/ai_coach_service.dart';

/// Conversational UI for the AI coach.
///
/// While [AiCoachService.isAvailable] is false (always in Phase 02) the screen
/// shows a dedicated "not connected" state and the composer is disabled, so
/// nothing looks like it works when it does not. The conversation view below
/// is kept intact for the future connected service.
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
    await ref.read(coachControllerProvider.notifier).send(text);
    if (!mounted || !_scroll.hasClients) return;
    final target = _scroll.position.maxScrollExtent;
    final duration = AppMotion.duration(context, AppMotion.medium);
    if (duration == Duration.zero) {
      _scroll.jumpTo(target);
    } else {
      await _scroll.animateTo(target, duration: duration, curve: AppMotion.standard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(coachControllerProvider);
    final available = ref.watch(aiCoachServiceProvider).isAvailable;
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);

    final Widget body;
    if (!available) {
      body = const _NotConnected();
    } else if (state.messages.isEmpty) {
      body = _Suggestions(onPrompt: _send);
    } else {
      body = ListView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
        children: [
          for (final m in state.messages) _Bubble(message: m),
          if (state.sending)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Row(
                children: [
                  const LifeLoadingState(compact: true),
                  AppSpacing.gapSm,
                  Text(l10n.coachWaiting, style: text.bodySmall),
                ],
              ),
            ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: LifeNotice(
                key: const Key('coach-error'),
                icon: state.error == CoachError.unavailable
                    ? Icons.cloud_off_outlined
                    : Icons.error_outline,
                message: state.error == CoachError.unavailable
                    ? l10n.coachErrorUnavailable
                    : l10n.coachErrorFailed,
              ),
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
            if (!available)
              LifeBadge(
                key: const Key('coach-status'),
                label: l10n.coachStatusNotConnected,
                icon: Icons.cloud_off_outlined,
              ),
          ],
        ),
        actions: [
          if (state.messages.isNotEmpty)
            IconButton(
              tooltip: l10n.coachClear,
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: ref.read(coachControllerProvider.notifier).clear,
            ),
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

/// Dedicated, honest unavailable state (Phase 02).
class _NotConnected extends StatelessWidget {
  const _NotConnected();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    final items = [
      (Icons.today_outlined, l10n.coachPromptPlanDay),
      (Icons.insights_outlined, l10n.coachPromptProductivity),
      (Icons.center_focus_strong_outlined, l10n.coachPromptFocus),
      (Icons.flag_outlined, l10n.coachPromptGoals),
      (Icons.repeat, l10n.coachPromptHabits),
    ];
    return LifeScrollBody(
      bottomPadding: AppSpacing.xl,
      children: [
        LifeEmptyState(
          key: const Key('coach-not-connected'),
          icon: Icons.cloud_off_outlined,
          title: l10n.coachNotConnectedTitle,
          message: l10n.coachNotConnectedBody,
        ),
        LifeSettingsGroup(
          title: l10n.coachCapabilitiesTitle,
          children: [
            for (final (icon, label) in items)
              ListTile(
                leading: Icon(icon, size: AppSizes.iconMd, color: colors.textSecondary),
                title: Text(label, style: text.bodyMedium),
                trailing: LifeBadge(label: l10n.soonBadge),
              ),
          ],
        ),
      ],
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

  final CoachMessage message;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    final mine = message.role == CoachRole.user;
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
                  AppSpacing.gapXs,
                  Text(LifeFormat.time(context, message.createdAt), style: text.labelSmall),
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
                maxLength: CoachMessage.maxLength,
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
