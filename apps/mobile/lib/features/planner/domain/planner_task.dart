import 'package:flutter/foundation.dart';

import '../../../core/time/clock.dart';

enum TaskPriority { low, medium, high }

enum TaskCategory { work, personal, health, learning, home, other }

/// A planned task. Immutable; update with [copyWith].
@immutable
class PlannerTask {
  const PlannerTask({
    required this.id,
    required this.title,
    required this.start,
    this.end,
    this.description,
    this.notes,
    this.priority = TaskPriority.medium,
    this.category = TaskCategory.personal,
    this.completed = false,
    this.completedAt,
    this.createdAt,
    this.updatedAt,
  });

  static const maxTitleLength = 120;
  static const maxTextLength = 1000;

  final String id;
  final String title;
  final String? description;
  final String? notes;

  /// Start date and time (local).
  final DateTime start;

  /// Optional end time on the same day as [start].
  final DateTime? end;
  final TaskPriority priority;
  final TaskCategory category;
  final bool completed;

  /// When the task was marked done (UTC); null while open.
  final DateTime? completedAt;

  /// Record timestamps (UTC). Set by the controller when the task is stored.
  final DateTime? createdAt;
  final DateTime? updatedAt;

  DateTime get date => LocalDates.dateOnly(start);

  /// Planned duration, only when an end time is set.
  Duration? get duration => end?.difference(start);

  PlannerTask copyWith({
    String? title,
    String? Function()? description,
    String? Function()? notes,
    DateTime? start,
    DateTime? Function()? end,
    TaskPriority? priority,
    TaskCategory? category,
    bool? completed,
    DateTime? Function()? completedAt,
    DateTime? updatedAt,
  }) => PlannerTask(
    id: id,
    title: title ?? this.title,
    description: description != null ? description() : this.description,
    notes: notes != null ? notes() : this.notes,
    start: start ?? this.start,
    end: end != null ? end() : this.end,
    priority: priority ?? this.priority,
    category: category ?? this.category,
    completed: completed ?? this.completed,
    completedAt: completedAt != null ? completedAt() : this.completedAt,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

enum TaskFieldError { titleRequired, titleTooLong, endNotAfterStart }

/// Pure validation used by the task form and by the controller.
Set<TaskFieldError> validateTask({required String title, required DateTime start, DateTime? end}) {
  final trimmed = title.trim();
  return {
    if (trimmed.isEmpty) TaskFieldError.titleRequired,
    if (trimmed.length > PlannerTask.maxTitleLength) TaskFieldError.titleTooLong,
    if (end != null && !end.isAfter(start)) TaskFieldError.endNotAfterStart,
  };
}

/// Ordering used everywhere: by start time, then higher priority first.
int compareTasksChronologically(PlannerTask a, PlannerTask b) {
  final byStart = a.start.compareTo(b.start);
  if (byStart != 0) return byStart;
  return b.priority.index.compareTo(a.priority.index);
}

/// Up to [limit] open tasks of a day, most important first.
List<PlannerTask> topPriorities(Iterable<PlannerTask> dayTasks, {int limit = 3}) {
  final open = dayTasks.where((t) => !t.completed).toList()
    ..sort((a, b) {
      final byPriority = b.priority.index.compareTo(a.priority.index);
      return byPriority != 0 ? byPriority : a.start.compareTo(b.start);
    });
  return open.take(limit).toList();
}
