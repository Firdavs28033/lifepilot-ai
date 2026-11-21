import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/goal.dart';

String goalCategoryLabel(AppLocalizations l10n, GoalCategory c) => switch (c) {
  GoalCategory.career => l10n.goalCategoryCareer,
  GoalCategory.education => l10n.goalCategoryEducation,
  GoalCategory.health => l10n.goalCategoryHealth,
  GoalCategory.finance => l10n.goalCategoryFinance,
  GoalCategory.relationships => l10n.goalCategoryRelationships,
  GoalCategory.personalGrowth => l10n.goalCategoryPersonalGrowth,
  GoalCategory.other => l10n.goalCategoryOther,
};

IconData goalCategoryIcon(GoalCategory c) => switch (c) {
  GoalCategory.career => Icons.trending_up,
  GoalCategory.education => Icons.school_outlined,
  GoalCategory.health => Icons.favorite_outline,
  GoalCategory.finance => Icons.savings_outlined,
  GoalCategory.relationships => Icons.people_outline,
  GoalCategory.personalGrowth => Icons.spa_outlined,
  GoalCategory.other => Icons.flag_outlined,
};

String goalProgressText(AppLocalizations l10n, Goal goal) => goal.milestones.isEmpty
    ? l10n.goalNoMilestones
    : l10n.goalProgressLabel(goal.milestonesDone.toString(), goal.milestones.length.toString());

String? goalTargetText(BuildContext context, Goal goal) {
  final target = goal.targetDate;
  if (target == null) return null;
  return AppLocalizations.of(context).goalTargetLabel(LifeFormat.shortDate(context, target));
}
