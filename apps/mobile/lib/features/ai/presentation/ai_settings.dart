import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/ai_controller.dart';
import '../data/ai_api.dart';
import '../domain/ai_models.dart';
import 'ai_widgets.dart';

String aiCategoryLabel(AppLocalizations l10n, AiCategory c) => switch (c) {
  AiCategory.tasks => l10n.aiCategoryTasks,
  AiCategory.goals => l10n.aiCategoryGoals,
  AiCategory.habits => l10n.aiCategoryHabits,
  AiCategory.preferences => l10n.aiCategoryPreferences,
  AiCategory.conversationHistory => l10n.aiCategoryHistory,
  AiCategory.memory => l10n.aiCategoryMemory,
};

/// Opt-in screen shown before the first AI request (docs/AI_PRIVACY.md §1).
class AiConsentScreen extends ConsumerStatefulWidget {
  const AiConsentScreen({super.key});

  @override
  ConsumerState<AiConsentScreen> createState() => _AiConsentScreenState();
}

class _AiConsentScreenState extends ConsumerState<AiConsentScreen> {
  // Minimal by default: memory off until the user turns it on.
  final _categories = {
    AiCategory.tasks,
    AiCategory.goals,
    AiCategory.habits,
    AiCategory.preferences,
    AiCategory.conversationHistory,
  };
  var _busy = false;

  Future<void> _accept() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await ref
          .read(aiAccessProvider.notifier)
          .acceptConsent(categories: _categories, memory: _categories.contains(AiCategory.memory));
      if (mounted) context.pop();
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
    Widget point(IconData icon, String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppSizes.iconLg),
          AppSpacing.gapMd,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                AppSpacing.gapXs,
                Text(body, style: text.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.aiConsentTitle)),
      body: LifeScrollBody(
        children: [
          point(Icons.auto_awesome, l10n.aiConsentWhatTitle, l10n.aiConsentWhatBody),
          point(
            Icons.cloud_upload_outlined,
            l10n.aiConsentProviderTitle,
            l10n.aiConsentProviderBody,
          ),
          point(
            Icons.inventory_2_outlined,
            l10n.aiConsentRetentionTitle,
            l10n.aiConsentRetentionBody,
          ),
          point(Icons.toggle_off_outlined, l10n.aiConsentControlTitle, l10n.aiConsentControlBody),
          Text(l10n.aiConsentCategoriesTitle, style: text.titleMedium),
          AppSpacing.gapSm,
          for (final c in AiCategory.values)
            SwitchListTile(
              key: Key('ai-category-${c.wire}'),
              contentPadding: EdgeInsets.zero,
              title: Text(aiCategoryLabel(l10n, c)),
              value: _categories.contains(c),
              onChanged: (v) => setState(() => v ? _categories.add(c) : _categories.remove(c)),
            ),
          AppSpacing.gapXl,
          LifePrimaryButton(
            key: const Key('ai-consent-accept'),
            label: l10n.aiConsentAccept,
            loading: _busy,
            onPressed: _busy ? null : _accept,
          ),
          AppSpacing.gapMd,
          TextButton(onPressed: () => context.pop(), child: Text(l10n.aiConsentLater)),
        ],
      ),
    );
  }
}

final _memoriesProvider = FutureProvider.autoDispose<List<AiMemory>>(
  (ref) => ref.watch(aiApiProvider).memories(),
);
final _usageProvider = FutureProvider.autoDispose<AiUsage>(
  (ref) => ref.watch(aiApiProvider).usage(),
);

/// AI preferences, memory manager and usage (Profile → AI coach & privacy).
class AiSettingsScreen extends ConsumerWidget {
  const AiSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final access = ref.watch(aiAccessProvider);
    final prefs = access.preferences;
    final controller = ref.read(aiAccessProvider.notifier);

    Future<void> update(Map<String, Object?> changes) async {
      try {
        await controller.update(changes);
      } on Object catch (e) {
        if (context.mounted) LifeSnackbar.show(context, aiErrorText(l10n, aiErrorKind(e)));
      }
    }

    if (access.availability != AiAvailability.ready || prefs == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.aiSettingsTitle)),
        body: LifeScrollBody(
          children: [
            AiUnavailableNotice(
              availability: access.availability,
              onAction: () => access.availability == AiAvailability.offline
                  ? controller.refresh()
                  : context.push(AppRoutes.aiConsent),
            ),
          ],
        ),
      );
    }
    final categories = prefs.categories;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.aiSettingsTitle)),
      body: LifeScrollBody(
        children: [
          Text(l10n.aiConsentCategoriesTitle, style: text.titleMedium),
          for (final c in AiCategory.values.where((c) => c != AiCategory.memory))
            SwitchListTile(
              key: Key('ai-setting-${c.wire}'),
              contentPadding: EdgeInsets.zero,
              title: Text(aiCategoryLabel(l10n, c)),
              value: categories.contains(c),
              onChanged: (v) => update({
                'permitted_categories': [
                  for (final x in categories)
                    if (x != c) x.wire,
                  if (v) c.wire,
                ],
              }),
            ),
          SwitchListTile(
            key: const Key('ai-setting-memory'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.aiCategoryMemory),
            subtitle: Text(l10n.aiMemoryNote),
            value: prefs.memoryEnabled && categories.contains(AiCategory.memory),
            onChanged: (v) => update({
              'memory_enabled': v,
              'permitted_categories': [
                for (final x in categories)
                  if (x != AiCategory.memory) x.wire,
                if (v) AiCategory.memory.wire,
              ],
            }),
          ),
          AppSpacing.gapLg,
          Text(l10n.aiCoachingStyle, style: text.titleMedium),
          AppSpacing.gapSm,
          LifeSegmentedControl<String>(
            key: const Key('ai-coaching-style'),
            options: [
              LifeSegmentOption(value: 'gentle', label: l10n.aiStyleGentle),
              LifeSegmentOption(value: 'balanced', label: l10n.aiStyleBalanced),
              LifeSegmentOption(value: 'direct', label: l10n.aiStyleDirect),
            ],
            selected: prefs.coachingStyle,
            onChanged: (v) => update({'coaching_style': v}),
          ),
          AppSpacing.gapXl,
          Text(l10n.aiMemoriesTitle, style: text.titleMedium),
          AppSpacing.gapSm,
          const _MemoryList(),
          AppSpacing.gapXl,
          Text(l10n.aiUsageTitle, style: text.titleMedium),
          AppSpacing.gapSm,
          ref
              .watch(_usageProvider)
              .when(
                data: (u) => Text(
                  l10n.aiUsageBody(
                    '${u.today}',
                    '${u.dailyLimit}',
                    '${u.month}',
                    '${u.monthlyLimit}',
                  ),
                  key: const Key('ai-usage'),
                  style: text.bodyMedium,
                ),
                loading: () => const LinearProgressIndicator(),
                error: (_, _) => Text(l10n.aiErrorOffline, style: text.bodySmall),
              ),
          AppSpacing.gapSm,
          Text(l10n.aiRetentionNote, style: text.bodySmall),
          AppSpacing.gapXl,
          LifeSecondaryButton(
            key: const Key('ai-turn-off'),
            label: l10n.aiTurnOff,
            icon: Icons.toggle_off_outlined,
            onPressed: () => update({'ai_enabled': false}),
          ),
        ],
      ),
    );
  }
}

class _MemoryList extends ConsumerWidget {
  const _MemoryList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final api = ref.read(aiApiProvider);
    return ref
        .watch(_memoriesProvider)
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => Text(l10n.aiErrorOffline, style: text.bodySmall),
          data: (memories) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (memories.isEmpty) Text(l10n.aiMemoriesEmpty, style: text.bodySmall),
              for (final m in memories)
                ListTile(
                  key: Key('memory-${m.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(m.content),
                  subtitle: Text(m.source == 'user' ? l10n.aiMemoryByYou : l10n.aiMemoryByAi),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.edit,
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () async {
                          final value = await showLifeTextPrompt(
                            context,
                            title: l10n.aiMemoryEdit,
                            initial: m.content,
                            saveLabel: l10n.save,
                            cancelLabel: l10n.cancel,
                            maxLength: 500,
                            capitalization: TextCapitalization.sentences,
                            inputKey: Key('memory-edit-${m.id}'),
                          );
                          if (value == null || value.trim().isEmpty) return;
                          await api.updateMemory(m.id, value.trim());
                          ref.invalidate(_memoriesProvider);
                        },
                      ),
                      IconButton(
                        key: Key('memory-delete-${m.id}'),
                        tooltip: l10n.aiMemoryDelete,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await api.deleteMemory(m.id);
                          ref.invalidate(_memoriesProvider);
                        },
                      ),
                    ],
                  ),
                ),
              if (memories.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('memory-clear'),
                    onPressed: () async {
                      final ok = await LifeConfirmationDialog.show(
                        context,
                        title: l10n.aiMemoryClear,
                        message: l10n.aiMemoryClearConfirm,
                        confirmLabel: l10n.aiMemoryClear,
                        cancelLabel: l10n.cancel,
                        destructive: true,
                      );
                      if (!ok) return;
                      await api.clearMemories();
                      ref.invalidate(_memoriesProvider);
                    },
                    child: Text(l10n.aiMemoryClear),
                  ),
                ),
            ],
          ),
        );
  }
}
