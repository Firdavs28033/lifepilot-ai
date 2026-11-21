import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';

/// Circular progress. [value] is 0..1, or null for "no data" (empty track,
/// no fake progress). Value changes animate unless reduced motion is on.
class LifeProgressRing extends StatelessWidget {
  const LifeProgressRing({
    super.key,
    required this.value,
    required this.semanticLabel,
    this.size = AppSizes.progressRingLg,
    this.strokeWidth = 10,
    this.center,
    this.color,
  });

  final double? value;
  final String semanticLabel;
  final double size;
  final double strokeWidth;
  final Widget? center;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final target = (value ?? 0).clamp(0.0, 1.0);
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: target),
          duration: AppMotion.duration(context, AppMotion.slow),
          curve: AppMotion.standard,
          builder: (context, animated, child) => CustomPaint(
            painter: _RingPainter(
              progress: animated,
              track: colors.surfaceMuted,
              fill: color ?? colors.accent,
              strokeWidth: strokeWidth,
            ),
            child: child,
          ),
          child: center == null ? null : Center(child: center),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.track,
    required this.fill,
    required this.strokeWidth,
  });

  final double progress;
  final Color track;
  final Color fill;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(strokeWidth / 2);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arcRect, 0, math.pi * 2, false, base..color = track);
    if (progress > 0) {
      canvas.drawArc(arcRect, -math.pi / 2, math.pi * 2 * progress, false, base..color = fill);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.track != track ||
      old.fill != fill ||
      old.strokeWidth != strokeWidth;
}
