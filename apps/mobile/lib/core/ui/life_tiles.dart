import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';
import 'life_card.dart';

/// Section title with an optional trailing action ("See all").
class LifeSectionHeader extends StatelessWidget {
  const LifeSectionHeader({super.key, required this.title, this.actionLabel, this.onAction});

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleMedium),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

/// Animated completion checkbox with haptic feedback.
class LifeCheck extends StatelessWidget {
  const LifeCheck({
    super.key,
    required this.checked,
    required this.onChanged,
    required this.semanticLabel,
  });

  final bool checked;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final duration = AppMotion.duration(context, AppMotion.medium);
    return Semantics(
      // Own node: screen readers can focus the checkbox separately from the row.
      container: true,
      label: semanticLabel,
      checked: checked,
      button: true,
      excludeSemantics: true,
      child: InkResponse(
        radius: AppSizes.minTouchTarget / 2,
        onTap: onChanged == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onChanged!(!checked);
              },
        child: SizedBox.square(
          dimension: AppSizes.minTouchTarget,
          child: Center(
            child: AnimatedContainer(
              duration: duration,
              curve: AppMotion.standard,
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: checked ? scheme.primary : Colors.transparent,
                shape: BoxShape.circle,
                border: Border.all(color: checked ? scheme.primary : scheme.outline, width: 1.5),
              ),
              child: AnimatedSwitcher(
                duration: duration,
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: checked
                    ? Icon(
                        Icons.check,
                        key: const ValueKey('on'),
                        size: AppSizes.iconSm,
                        color: scheme.onPrimary,
                      )
                    : const SizedBox.shrink(key: ValueKey('off')),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A planned task row.
class LifeTaskTile extends StatelessWidget {
  const LifeTaskTile({
    super.key,
    required this.title,
    required this.completed,
    required this.toggleSemanticLabel,
    this.subtitle,
    this.badges = const [],
    this.accent,
    this.trailing,
    this.onToggle,
    this.onTap,
  });

  final String title;

  /// Optional trailing control (e.g. an options menu).
  final Widget? trailing;

  /// Usually the time ("09:00 – 10:30"); shown with a clock icon.
  final String? subtitle;
  final bool completed;
  final String toggleSemanticLabel;
  final List<Widget> badges;

  /// Optional leading accent strip (e.g. priority). Decorative only — the
  /// meaning is always also carried by a text badge.
  final Color? accent;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    return LifeCard(
      onTap: onTap,
      padding: EdgeInsets.zero,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedContainer(
              duration: AppMotion.duration(context, AppMotion.medium),
              width: 4,
              color: completed || accent == null ? Colors.transparent : accent,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Center(
                child: LifeCheck(
                  checked: completed,
                  onChanged: onToggle,
                  semanticLabel: toggleSemanticLabel,
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: AppMotion.duration(context, AppMotion.medium),
                      style: (text.bodyLarge ?? const TextStyle()).copyWith(
                        fontWeight: FontWeight.w600,
                        color: completed ? colors.textSecondary : colors.textPrimary,
                        decoration: completed ? TextDecoration.lineThrough : null,
                      ),
                      child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ),
                    if (subtitle != null || badges.isNotEmpty) ...[
                      AppSpacing.gapXs,
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (subtitle != null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.schedule, size: 14, color: colors.textSecondary),
                                AppSpacing.gapXs,
                                Text(subtitle!, style: text.bodySmall),
                              ],
                            ),
                          ...badges,
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (trailing != null) Center(child: trailing),
          ],
        ),
      ),
    );
  }
}

/// Square-ish creation shortcut used on Today ("Task", "Goal", "Habit").
/// [semanticLabel] carries the full action ("Add task") for screen readers.
class LifeQuickActionTile extends StatelessWidget {
  const LifeQuickActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = LifeColors.of(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: LifeCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: AppRadius.mdAll,
              ),
              child: Icon(icon, size: AppSizes.iconMd, color: colors.accent),
            ),
            AppSpacing.gapSm,
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ],
        ),
      ),
    );
  }
}

/// A habit checklist row.
class LifeHabitTile extends StatelessWidget {
  const LifeHabitTile({
    super.key,
    required this.title,
    required this.checked,
    required this.toggleSemanticLabel,
    this.subtitle,
    this.trailing,
    this.onToggle,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool checked;
  final String toggleSemanticLabel;
  final Widget? trailing;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LifeCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          LifeCheck(checked: checked, onChanged: onToggle, semanticLabel: toggleSemanticLabel),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
                  if (subtitle != null) Text(subtitle!, style: text.bodySmall),
                ],
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Goal summary card. [progress] null means "no measurable progress yet"
/// (no milestones) and renders no bar — never a made-up percentage.
class LifeGoalCard extends StatelessWidget {
  const LifeGoalCard({
    super.key,
    required this.title,
    required this.categoryLabel,
    required this.progressLabel,
    this.progress,
    this.targetLabel,
    this.completed = false,
    this.onTap,
  });

  final String title;
  final String categoryLabel;
  final double? progress;
  final String progressLabel;
  final String? targetLabel;
  final bool completed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    return LifeCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(categoryLabel.toUpperCase(), style: text.labelSmall)),
              if (completed) Icon(Icons.check_circle, size: AppSizes.iconMd, color: colors.accent),
            ],
          ),
          AppSpacing.gapXs,
          Text(title, style: text.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
          AppSpacing.gapMd,
          if (progress != null) ...[
            ClipRRect(
              borderRadius: AppRadius.pillAll,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: progress!.clamp(0.0, 1.0)),
                duration: AppMotion.duration(context, AppMotion.slow),
                curve: AppMotion.standard,
                builder: (context, value, _) => LinearProgressIndicator(
                  value: value,
                  minHeight: 6,
                  backgroundColor: colors.surfaceMuted,
                  color: colors.accent,
                ),
              ),
            ),
            AppSpacing.gapSm,
          ],
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              Text(progressLabel, style: text.bodySmall),
              if (targetLabel != null) Text(targetLabel!, style: text.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact metric card.
class LifeStatCard extends StatelessWidget {
  const LifeStatCard({
    super.key,
    required this.label,
    required this.value,
    this.caption,
    this.icon,
  });

  final String label;
  final String value;
  final String? caption;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    return LifeCard(
      semanticLabel: [label, value, ?caption].join(', '),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: AppSizes.iconSm, color: colors.textSecondary),
                  AppSpacing.gapXs,
                ],
                Expanded(child: Text(label, style: text.labelMedium, maxLines: 2)),
              ],
            ),
            AppSpacing.gapSm,
            Text(value, style: text.headlineSmall),
            if (caption != null) ...[AppSpacing.gapXs, Text(caption!, style: text.bodySmall)],
          ],
        ),
      ),
    );
  }
}
