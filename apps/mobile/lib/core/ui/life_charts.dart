import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';

/// One bar: [value] is 0..1, or null when there is nothing to measure
/// (rendered as an empty track, not as zero).
class LifeBarDatum {
  const LifeBarDatum({required this.label, required this.value, this.highlight = false});

  final String label;
  final double? value;
  final bool highlight;
}

/// Lightweight vertical bar chart (no chart dependency, decision 15).
class LifeBarChart extends StatelessWidget {
  const LifeBarChart({super.key, required this.data, required this.semanticLabel});

  final List<LifeBarDatum> data;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    final duration = AppMotion.duration(context, AppMotion.slow);
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox(
        height: AppSizes.chartHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final d in data)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, c) => Stack(
                            alignment: Alignment.bottomCenter,
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  color: colors.surfaceMuted,
                                  borderRadius: AppRadius.smAll,
                                ),
                              ),
                              TweenAnimationBuilder<double>(
                                tween: Tween(end: (d.value ?? 0).clamp(0.0, 1.0)),
                                duration: duration,
                                curve: AppMotion.standard,
                                builder: (context, v, _) => Container(
                                  height: c.maxHeight * v,
                                  decoration: BoxDecoration(
                                    color: d.highlight
                                        ? colors.accent
                                        : colors.accent.withValues(alpha: 0.55),
                                    borderRadius: AppRadius.smAll,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      AppSpacing.gapXs,
                      FittedBox(child: Text(d.label, style: text.labelSmall)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One segment of a [LifeDistributionBar].
class LifeSegment {
  const LifeSegment({required this.label, required this.value, required this.valueLabel});

  final String label;
  final double value;
  final String valueLabel;
}

/// Horizontal stacked bar with a legend. Values are relative weights.
class LifeDistributionBar extends StatelessWidget {
  const LifeDistributionBar({super.key, required this.segments});

  final List<LifeSegment> segments;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    final visible = [
      for (var i = 0; i < segments.length; i++)
        if (segments[i].value > 0) (index: i, segment: segments[i]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: AppRadius.pillAll,
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                for (final v in visible)
                  Expanded(
                    flex: (v.segment.value * 1000).round().clamp(1, 1 << 30),
                    child: Container(color: colors.chartColor(v.index)),
                  ),
              ],
            ),
          ),
        ),
        AppSpacing.gapMd,
        Wrap(
          spacing: AppSpacing.lg,
          runSpacing: AppSpacing.sm,
          children: [
            for (final v in visible)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: colors.chartColor(v.index),
                      shape: BoxShape.circle,
                    ),
                  ),
                  AppSpacing.gapXs,
                  Text('${v.segment.label} · ${v.segment.valueLabel}', style: text.bodySmall),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
