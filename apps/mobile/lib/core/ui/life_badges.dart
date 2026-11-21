import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Semantic tone for badges and indicators.
enum LifeTone { neutral, accent, success, warning, danger }

({Color fg, Color bg}) _toneColors(BuildContext context, LifeTone tone) {
  final status = StatusColors.of(context);
  final life = LifeColors.of(context);
  final scheme = Theme.of(context).colorScheme;
  return switch (tone) {
    LifeTone.neutral => (fg: life.textSecondary, bg: life.surfaceMuted),
    LifeTone.accent => (fg: scheme.onPrimaryContainer, bg: scheme.primaryContainer),
    LifeTone.success => (fg: status.successText, bg: status.success.withValues(alpha: 0.14)),
    LifeTone.warning => (fg: status.warningText, bg: status.warning.withValues(alpha: 0.16)),
    LifeTone.danger => (fg: status.dangerText, bg: status.danger.withValues(alpha: 0.14)),
  };
}

/// Small pill label. Always carries text, so meaning never relies on color.
class LifeBadge extends StatelessWidget {
  const LifeBadge({super.key, required this.label, this.tone = LifeTone.neutral, this.icon});

  final String label;
  final LifeTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = _toneColors(context, tone);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: c.fg);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xxs),
      decoration: BoxDecoration(color: c.bg, borderRadius: AppRadius.pillAll),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: c.fg), AppSpacing.gapXs],
          Flexible(
            child: Text(label, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

/// Priority levels understood by [LifePriorityBadge].
enum LifePriority { low, medium, high }

/// Priority indicator: tinted pill with flag icon + text label.
class LifePriorityBadge extends StatelessWidget {
  const LifePriorityBadge({super.key, required this.priority, required this.label});

  final LifePriority priority;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tone = switch (priority) {
      LifePriority.low => LifeTone.neutral,
      LifePriority.medium => LifeTone.warning,
      LifePriority.high => LifeTone.danger,
    };
    return LifeBadge(label: label, tone: tone, icon: Icons.flag_outlined);
  }
}

/// Exposed for components that need tone colors (e.g. habit day dots).
({Color fg, Color bg}) lifeToneColors(BuildContext context, LifeTone tone) =>
    _toneColors(context, tone);
