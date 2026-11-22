import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'life_buttons.dart';

/// Friendly empty state: layered icon illustration, title, explanation and up
/// to two actions (primary + secondary). Vertical space is kept modest so the
/// state never dominates a screen.
class LifeEmptyState extends StatelessWidget {
  const LifeEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// Compact variant for use inside cards.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final outer = compact ? 56.0 : 88.0;
    final inner = compact ? 40.0 : 60.0;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? AppSpacing.sm : AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Container(
              width: outer,
              height: outer,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.surfaceMuted,
                border: Border.all(color: colors.border),
              ),
              child: Container(
                width: inner,
                height: inner,
                decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primaryContainer),
                child: Icon(icon, size: compact ? AppSizes.iconMd : 28, color: colors.accent),
              ),
            ),
          ),
          SizedBox(height: compact ? AppSpacing.md : AppSpacing.lg),
          Text(
            title,
            textAlign: TextAlign.center,
            style: compact ? text.titleSmall : text.titleMedium,
          ),
          AppSpacing.gapXs,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(message, textAlign: TextAlign.center, style: text.bodySmall),
          ),
          if (actionLabel != null && onAction != null) ...[
            AppSpacing.gapLg,
            LifePrimaryButton(
              label: actionLabel!,
              onPressed: onAction,
              icon: Icons.add,
              expand: false,
            ),
          ],
          if (secondaryLabel != null && onSecondary != null) ...[
            AppSpacing.gapSm,
            LifeSecondaryButton(label: secondaryLabel!, onPressed: onSecondary, expand: false),
          ],
        ],
      ),
    );
  }
}

/// Compact transparency pill (e.g. "Prototype · temporary storage"). Tapping
/// opens a sheet with the full explanation, so the screen stays uncluttered
/// while the information remains one tap away and screen-reader accessible.
class LifeInfoPill extends StatelessWidget {
  const LifeInfoPill({
    super.key,
    required this.label,
    required this.sheetTitle,
    required this.sheetMessage,
    required this.closeLabel,
    this.icon = Icons.info_outline,
  });

  final String label;
  final String sheetTitle;
  final String sheetMessage;
  final String closeLabel;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        button: true,
        label: '$label. $sheetMessage',
        excludeSemantics: true,
        child: Material(
          color: colors.surfaceMuted,
          shape: StadiumBorder(side: BorderSide(color: colors.border)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => showModalBottomSheet<void>(
              context: context,
              useSafeArea: true,
              builder: (context) => Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(icon, color: colors.accent),
                        AppSpacing.gapSm,
                        Expanded(child: Text(sheetTitle, style: text.titleLarge)),
                      ],
                    ),
                    AppSpacing.gapMd,
                    Text(sheetMessage, style: text.bodyMedium),
                    AppSpacing.gapXl,
                    LifePrimaryButton(
                      label: closeLabel,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSizes.minTouchTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: AppSizes.iconSm, color: colors.textSecondary),
                    AppSpacing.gapXs,
                    Flexible(
                      child: Text(
                        label,
                        style: text.labelMedium?.copyWith(color: colors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading state. Pass [message] for screen-level loading; omit it for inline spinners.
class LifeLoadingState extends StatelessWidget {
  const LifeLoadingState({super.key, this.message, this.compact = false});

  final String? message;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final indicator = SizedBox.square(
      dimension: compact ? AppSizes.iconSm : 32,
      child: CircularProgressIndicator(strokeWidth: compact ? 2 : 3),
    );
    if (message == null) return Center(child: indicator);
    return Semantics(
      liveRegion: true,
      label: message,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            indicator,
            AppSpacing.gapMd,
            Text(message!, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

/// Error state with an optional retry. Show localized messages only —
/// never raw exception text, which can leak internal details.
class LifeErrorState extends StatelessWidget {
  const LifeErrorState({super.key, required this.message, this.onRetry, this.retryLabel});

  final String message;
  final VoidCallback? onRetry;
  final String? retryLabel;

  @override
  Widget build(BuildContext context) {
    final danger = StatusColors.of(context).danger;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: danger, size: 32),
            AppSpacing.gapMd,
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (onRetry != null && retryLabel != null) ...[
              AppSpacing.gapMd,
              LifeSecondaryButton(
                label: retryLabel!,
                onPressed: onRetry,
                icon: Icons.refresh,
                expand: false,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Inline transparency notice (prototype data, AI availability, etc.).
class LifeNotice extends StatelessWidget {
  const LifeNotice({super.key, required this.message, this.icon = Icons.info_outline});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: AppRadius.mdAll,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppSizes.iconMd, color: colors.textSecondary),
          AppSpacing.gapSm,
          // Primary text colour: secondary text on the muted surface is below WCAG AA.
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
