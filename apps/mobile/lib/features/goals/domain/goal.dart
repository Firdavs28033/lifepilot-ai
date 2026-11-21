import 'package:flutter/foundation.dart';

enum GoalCategory { career, education, health, finance, relationships, personalGrowth, other }

@immutable
class Milestone {
  const Milestone({
    required this.id,
    required this.title,
    this.done = false,
    this.completedAt,
    this.sortOrder = 0,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final bool done;

  /// When the milestone was completed (UTC); null while open.
  final DateTime? completedAt;

  /// Position within its goal (0-based, stable).
  final int sortOrder;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Milestone copyWith({
    String? title,
    bool? done,
    DateTime? Function()? completedAt,
    DateTime? updatedAt,
  }) => Milestone(
    id: id,
    title: title ?? this.title,
    done: done ?? this.done,
    completedAt: completedAt != null ? completedAt() : this.completedAt,
    sortOrder: sortOrder,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

@immutable
class Goal {
  const Goal({
    required this.id,
    required this.title,
    required this.category,
    this.description,
    this.targetDate,
    this.milestones = const [],
    this.completed = false,
    this.completedAt,
    this.createdAt,
    this.updatedAt,
  });

  static const maxTitleLength = 120;
  static const maxMilestones = 20;

  final String id;
  final String title;
  final String? description;
  final GoalCategory category;
  final DateTime? targetDate;
  final List<Milestone> milestones;

  /// Set explicitly by the user — never inferred.
  final bool completed;

  /// When the goal was marked achieved (UTC); null while active.
  final DateTime? completedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  int get milestonesDone => milestones.where((m) => m.done).length;

  /// Share of milestones done, or null when the goal has no milestones.
  /// Progress is only ever derived from milestones the user recorded.
  double? get progress => milestones.isEmpty ? null : milestonesDone / milestones.length;

  Goal copyWith({
    String? title,
    String? Function()? description,
    GoalCategory? category,
    DateTime? Function()? targetDate,
    List<Milestone>? milestones,
    bool? completed,
    DateTime? Function()? completedAt,
    DateTime? updatedAt,
  }) => Goal(
    id: id,
    title: title ?? this.title,
    description: description != null ? description() : this.description,
    category: category ?? this.category,
    targetDate: targetDate != null ? targetDate() : this.targetDate,
    milestones: milestones ?? this.milestones,
    completed: completed ?? this.completed,
    completedAt: completedAt != null ? completedAt() : this.completedAt,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

enum GoalFieldError { titleRequired, titleTooLong, targetDateInPast }

Set<GoalFieldError> validateGoal({
  required String title,
  required DateTime today,
  DateTime? targetDate,
}) {
  final trimmed = title.trim();
  return {
    if (trimmed.isEmpty) GoalFieldError.titleRequired,
    if (trimmed.length > Goal.maxTitleLength) GoalFieldError.titleTooLong,
    if (targetDate != null && targetDate.isBefore(today)) GoalFieldError.targetDateInPast,
  };
}
