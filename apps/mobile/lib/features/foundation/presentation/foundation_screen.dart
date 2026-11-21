import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/app_info/app_version_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../data/backend_status_repository.dart';

/// System status (Profile → About): the Phase 01 end-to-end check of the
/// backend readiness endpoint. The only screen that calls the backend.
class FoundationScreen extends ConsumerWidget {
  const FoundationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    final version = ref.watch(appVersionProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.aboutSystemStatus)),
      body: LifeScrollBody(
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
        ],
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
          const LifeLoadingState(compact: true),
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

    return LifeCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.backendStatusTitle, style: Theme.of(context).textTheme.titleMedium),
          AppSpacing.gapMd,
          Row(
            children: [
              Expanded(child: content),
              TextButton(
                onPressed: status.isLoading ? null : () => ref.invalidate(backendStatusProvider),
                child: Text(l10n.retry),
              ),
            ],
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
        Icon(icon, color: color, size: AppSizes.iconMd),
        AppSpacing.gapSm,
        Flexible(child: Text(label, key: const Key('backend-status-label'))),
      ],
    );
  }
}
