import 'package:material_ui/material_ui.dart';

import '../l10n/formatters.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';
import '../time/clock.dart';

/// Week strip with previous/next week buttons. Days with items show a dot.
class LifeDateSelector extends StatelessWidget {
  const LifeDateSelector({
    super.key,
    required this.selected,
    required this.today,
    required this.firstWeekday,
    required this.onSelected,
    required this.previousWeekLabel,
    required this.nextWeekLabel,
    this.markedDays = const {},
  });

  final DateTime selected;
  final DateTime today;
  final int firstWeekday;
  final ValueChanged<DateTime> onSelected;
  final String previousWeekLabel;
  final String nextWeekLabel;

  /// Date-only values that have at least one item.
  final Set<DateTime> markedDays;

  @override
  Widget build(BuildContext context) {
    final days = LocalDates.weekOf(selected, firstWeekday);
    return Row(
      children: [
        IconButton(
          tooltip: previousWeekLabel,
          icon: const Icon(Icons.chevron_left),
          onPressed: () => onSelected(LocalDates.addDays(selected, -7)),
        ),
        for (final day in days)
          Expanded(
            child: _DayCell(
              day: day,
              selected: LocalDates.isSameDay(day, selected),
              isToday: LocalDates.isSameDay(day, today),
              marked: markedDays.contains(LocalDates.dateOnly(day)),
              onTap: () => onSelected(day),
            ),
          ),
        IconButton(
          tooltip: nextWeekLabel,
          icon: const Icon(Icons.chevron_right),
          onPressed: () => onSelected(LocalDates.addDays(selected, 7)),
        ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.selected,
    required this.isToday,
    required this.marked,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;
  final bool isToday;
  final bool marked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = LifeColors.of(context);
    final text = Theme.of(context).textTheme;
    final fg = selected ? scheme.onPrimary : colors.textPrimary;
    return Semantics(
      selected: selected,
      button: true,
      label: LifeFormat.fullDate(context, day),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.mdAll,
        child: AnimatedContainer(
          duration: AppMotion.duration(context, AppMotion.medium),
          curve: AppMotion.standard,
          margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: selected ? scheme.primary : Colors.transparent,
            borderRadius: AppRadius.mdAll,
            border: isToday && !selected ? Border.all(color: colors.accent, width: 1.5) : null,
            boxShadow: selected ? AppShadows.soft(Theme.of(context).brightness) : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                child: Text(
                  LifeFormat.weekdayShort(context, day),
                  style: text.labelSmall?.copyWith(
                    color: selected ? scheme.onPrimary : colors.textSecondary,
                  ),
                ),
              ),
              AppSpacing.gapXs,
              Text(
                '${day.day}',
                style: text.titleMedium?.copyWith(
                  color: fg,
                  fontWeight: selected || isToday ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              AppSpacing.gapXs,
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: marked
                      ? (selected ? scheme.onPrimary : colors.accent)
                      : Colors.transparent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
