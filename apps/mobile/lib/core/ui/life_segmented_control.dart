import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';

/// One option of a [LifeSegmentedControl].
class LifeSegmentOption<T> {
  const LifeSegmentOption({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// Equal-width segmented control. Unlike Material's `SegmentedButton`, labels
/// wrap onto two lines instead of overflowing, so long Russian/Uzbek labels
/// at 200% text still fit a 320 dp phone. Each option is a 48 dp+ target and
/// exposes selected / mutually-exclusive semantics.
class LifeSegmentedControl<T> extends StatelessWidget {
  const LifeSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final List<LifeSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xs),
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: AppRadius.mdAll,
        border: Border.all(color: colors.border),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final o in options)
              Expanded(
                child: _Segment(
                  option: o,
                  selected: o.value == selected,
                  onTap: () {
                    if (o.value == selected) return;
                    HapticFeedback.selectionClick();
                    onChanged(o.value);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Segment<T> extends StatelessWidget {
  const _Segment({required this.option, required this.selected, required this.onTap});

  final LifeSegmentOption<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    final brightness = Theme.of(context).brightness;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: option.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.smAll,
        child: AnimatedContainer(
          duration: AppMotion.duration(context, AppMotion.medium),
          curve: AppMotion.standard,
          constraints: const BoxConstraints(minHeight: AppSizes.minTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
          decoration: BoxDecoration(
            color: selected ? colors.surface : Colors.transparent,
            borderRadius: AppRadius.smAll,
            boxShadow: selected ? AppShadows.soft(brightness) : null,
            border: selected && brightness == Brightness.dark
                ? Border.all(color: colors.border)
                : null,
          ),
          child: Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.xs,
              children: [
                if (option.icon != null)
                  Icon(
                    option.icon,
                    size: AppSizes.iconSm,
                    color: selected ? colors.accent : colors.textPrimary,
                  ),
                Text(
                  option.label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelLarge?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
