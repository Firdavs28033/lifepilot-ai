import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';
import 'life_buttons.dart';

/// Bordered surface card. Pass [onTap] to make it interactive.
class LifeCard extends StatelessWidget {
  const LifeCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.color,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final content = Padding(padding: padding, child: child);
    final card = Material(
      color: color ?? colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.lgAll,
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
    final wrapped = semanticLabel == null
        ? card
        : Semantics(label: semanticLabel, button: onTap != null, container: true, child: card);
    return onTap == null ? wrapped : LifePressFeedback(child: wrapped);
  }
}

/// One-shot fade + slight rise when a card first appears.
/// Skipped entirely under reduced motion. Never loops.
class LifeEntrance extends StatelessWidget {
  const LifeEntrance({super.key, required this.child, this.delayIndex = 0});

  final Widget child;

  /// Staggers sibling entrances by 40 ms each (capped).
  final int delayIndex;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return child;
    final stagger = Duration(milliseconds: 40 * delayIndex.clamp(0, 5));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.medium + stagger,
      curve: Interval(
        stagger.inMilliseconds / (AppMotion.medium + stagger).inMilliseconds,
        1,
        curve: AppMotion.standard,
      ),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 8), child: child),
      ),
    );
  }
}
