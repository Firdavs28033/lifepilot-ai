import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info/app_version_provider.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/theme_mode_controller.dart';
import '../../../core/widgets/loading_view.dart';
import '../../../core/widgets/responsive_layout.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../data/backend_status_repository.dart';

/// Phase 01 placeholder screen proving the foundation works end to end.
/// This is NOT the product dashboard.
class FoundationScreen extends ConsumerWidget {
  const FoundationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    final version = ref.watch(appVersionProvider);

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          child: ResponsiveBody(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.appTitle, style: textTheme.headlineMedium),
                AppSpacing.gapSm,
                Text(l10n.foundationSubtitle, style: textTheme.bodyLarge),
                AppSpacing.gapSm,
                Text(
                  l10n.appVersionLabel(version.valueOrNull ?? '—'),
                  key: const Key('app-version'),
                  style: textTheme.bodySmall,
                ),
                AppSpacing.gapXl,
                const _BackendStatusCard(),
                AppSpacing.gapLg,
                const _ThemeCard(),
                AppSpacing.gapLg,
                const _LanguageCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            AppSpacing.gapMd,
            child,
          ],
        ),
      ),
    );
  }
}

class _BackendStatusCard extends ConsumerWidget {
  const _BackendStatusCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = StatusColors.of(context);
    final status = ref.watch(backendStatusProvider);

    final Widget content = status.when(
      loading: () => Row(
        children: [
          const LoadingView(compact: true),
          AppSpacing.gapMd,
          Text(l10n.backendStatusChecking),
        ],
      ),
      // The repository maps all failures to a status; this branch is defensive.
      error: (_, _) => _StatusLine(
        icon: Icons.error_outline,
        color: colors.danger,
        label: l10n.genericErrorMessage,
      ),
      data: (value) => switch (value) {
        BackendStatus.connected => _StatusLine(
          icon: Icons.check_circle_outline,
          color: colors.success,
          label: l10n.backendStatusConnected,
        ),
        BackendStatus.degraded => _StatusLine(
          icon: Icons.warning_amber_outlined,
          color: colors.warning,
          label: l10n.backendStatusDegraded,
        ),
        BackendStatus.unreachable => _StatusLine(
          icon: Icons.cloud_off_outlined,
          color: colors.danger,
          label: l10n.backendStatusUnreachable,
        ),
      },
    );

    return _SectionCard(
      title: l10n.backendStatusTitle,
      child: Row(
        children: [
          Expanded(child: content),
          TextButton(
            onPressed: status.isLoading ? null : () => ref.invalidate(backendStatusProvider),
            child: Text(l10n.retry),
          ),
        ],
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.icon, required this.color, required this.label});

  final IconData icon;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: color, size: 20),
        AppSpacing.gapSm,
        Flexible(child: Text(label, key: const Key('backend-status-label'))),
      ],
    );
  }
}

class _ThemeCard extends ConsumerWidget {
  const _ThemeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final mode = ref.watch(themeModeControllerProvider);

    return _SectionCard(
      title: l10n.themeTitle,
      child: SegmentedButton<ThemeMode>(
        key: const Key('theme-selector'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: ThemeMode.system,
            icon: const Icon(Icons.brightness_auto_outlined),
            label: Text(l10n.themeSystem),
          ),
          ButtonSegment(
            value: ThemeMode.light,
            icon: const Icon(Icons.light_mode_outlined),
            label: Text(l10n.themeLight),
          ),
          ButtonSegment(
            value: ThemeMode.dark,
            icon: const Icon(Icons.dark_mode_outlined),
            label: Text(l10n.themeDark),
          ),
        ],
        selected: {mode},
        onSelectionChanged: (selection) =>
            ref.read(themeModeControllerProvider.notifier).setThemeMode(selection.first),
      ),
    );
  }
}

class _LanguageCard extends ConsumerWidget {
  const _LanguageCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final selected = ref.watch(localeControllerProvider);
    final controller = ref.read(localeControllerProvider.notifier);

    return _SectionCard(
      title: l10n.languageTitle,
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          ChoiceChip(
            label: Text(l10n.languageSystem),
            selected: selected == null,
            onSelected: (_) => controller.setLocale(null),
          ),
          for (final locale in AppLocales.supported)
            ChoiceChip(
              key: Key('locale-${locale.languageCode}'),
              label: Text(AppLocales.endonyms[locale.languageCode]!),
              selected: selected == locale,
              onSelected: (_) => controller.setLocale(locale),
            ),
        ],
      ),
    );
  }
}
