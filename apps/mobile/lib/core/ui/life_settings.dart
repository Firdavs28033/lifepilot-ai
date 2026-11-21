import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Grouped settings card: optional caption title, rows separated by hairlines.
class LifeSettingsGroup extends StatelessWidget {
  const LifeSettingsGroup({super.key, required this.children, this.title});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.xs, 0, AppSpacing.xs, AppSpacing.sm),
            child: Semantics(
              header: true,
              child: Text(
                title!,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: colors.textSecondary),
              ),
            ),
          ),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.lgAll,
            side: BorderSide(color: colors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  const Divider(height: 1, indent: AppSpacing.lg, endIndent: AppSpacing.lg),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One settings row: icon, title, optional one-line subtitle and trailing value.
class LifeSettingsTile extends StatelessWidget {
  const LifeSettingsTile({
    super.key,
    required this.title,
    this.icon,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
  });

  final String title;
  final IconData? icon;
  final String? subtitle;

  /// Current value shown on the trailing side (e.g. "Русский").
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    return ListTile(
      onTap: onTap,
      minTileHeight: 56,
      leading: icon == null ? null : Icon(icon, size: AppSizes.iconLg),
      title: Text(title, style: text.bodyLarge),
      subtitle: subtitle == null ? null : Text(subtitle!, style: text.bodySmall),
      trailing:
          trailing ??
          (value == null && onTap == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (value != null)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Text(
                          value!,
                          style: text.bodyMedium?.copyWith(color: colors.textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (onTap != null) ...[
                      AppSpacing.gapXs,
                      Icon(Icons.chevron_right, color: colors.textSecondary),
                    ],
                  ],
                )),
    );
  }
}

/// One choice in [showLifeOptionSheet].
class LifeOption<T> {
  const LifeOption({required this.value, required this.label, this.key, this.subtitle});

  final T value;
  final String label;
  final String? subtitle;
  final Key? key;
}

/// Single-choice bottom sheet. Resolves to `(value: …)` when the user picks an
/// option (the value itself may be null, e.g. "System default"), or null when
/// dismissed.
Future<({T value})?> showLifeOptionSheet<T>(
  BuildContext context, {
  required String title,
  required List<LifeOption<T>> options,
  required T selected,
  required String selectedLabel,
}) {
  return showModalBottomSheet<({T value})>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) {
      final text = Theme.of(context).textTheme;
      final scheme = Theme.of(context).colorScheme;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 0, AppSpacing.sm, AppSpacing.md),
              child: Semantics(header: true, child: Text(title, style: text.titleLarge)),
            ),
            for (final o in options)
              Semantics(
                selected: o.value == selected,
                child: ListTile(
                  key: o.key,
                  title: Text(o.label, style: text.bodyLarge),
                  subtitle: o.subtitle == null ? null : Text(o.subtitle!, style: text.bodySmall),
                  trailing: o.value == selected
                      ? Icon(
                          Icons.check_circle,
                          color: scheme.primary,
                          semanticLabel: selectedLabel,
                        )
                      : null,
                  selected: o.value == selected,
                  selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.5),
                  onTap: () => Navigator.of(context).pop((value: o.value)),
                ),
              ),
          ],
        ),
      );
    },
  );
}
