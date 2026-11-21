import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/ids.dart';
import '../../../core/data/persisted_list_controller.dart';
import '../../../core/time/clock.dart';
import '../data/habit_repository.dart';
import '../domain/habit.dart';

/// Habits preloaded from the database at startup (overridden in `main`).
final initialHabitsProvider = Provider<List<Habit>>((ref) => const []);

class HabitsController extends PersistedListController<Habit> {
  HabitRepository get _repo => ref.read(habitRepositoryProvider);

  DateTime get _today => LocalDates.dateOnly(ref.read(clockProvider)());

  DateTime get _now => ref.read(clockProvider)().toUtc();

  @override
  List<Habit> build() {
    ref.watch(habitRepositoryProvider);
    return listen();
  }

  @override
  Stream<List<Habit>> watchAll() => _repo.watchAll();

  @override
  Future<List<Habit>> fetchAll() => _repo.fetchAll();

  @override
  List<Habit> initialItems() => ref.read(initialHabitsProvider);

  Future<String> add({required String name, required Set<int> weekdays, String? note}) async {
    _ensureValid(name, weekdays);
    final now = _now;
    final habit = Habit(
      id: newUuid(),
      name: name.trim(),
      weekdays: Set.unmodifiable(weekdays),
      createdOn: _today,
      note: _clean(note),
      createdAt: now,
      updatedAt: now,
    );
    await persist([...state, habit], () => _repo.upsert(habit));
    return habit.id;
  }

  Future<void> update(Habit habit) {
    _ensureValid(habit.name, habit.weekdays);
    final updated = habit.copyWith(
      name: habit.name.trim(),
      note: () => _clean(habit.note),
      updatedAt: _now,
    );
    return persist(_replace(updated), () => _repo.upsert(updated));
  }

  Future<void> delete(String id) =>
      persist([...state.where((h) => h.id != id)], () => _repo.delete(id));

  /// Records [mark] for [day], or clears the record when [mark] is null.
  /// Future days cannot be marked.
  Future<void> setMark(String id, DateTime day, HabitMark? mark) {
    final d = LocalDates.dateOnly(day);
    if (d.isAfter(_today)) return Future.value();
    for (final h in state) {
      if (h.id != id) continue;
      final marks = Map<DateTime, HabitMark>.of(h.marks);
      if (mark == null) {
        marks.remove(d);
      } else {
        marks[d] = mark;
      }
      final updated = h.copyWith(marks: Map.unmodifiable(marks));
      return persist(_replace(updated), () => _repo.setRecord(id, d, mark, at: _now));
    }
    return Future.value();
  }

  /// Checklist toggle for today: done ↔ not recorded.
  Future<void> toggleToday(String id, bool done) =>
      setMark(id, _today, done ? HabitMark.done : null);

  List<Habit> _replace(Habit habit) => [for (final h in state) h.id == habit.id ? habit : h];

  static void _ensureValid(String name, Set<int> weekdays) {
    final errors = validateHabit(name: name, weekdays: weekdays);
    if (errors.isNotEmpty) throw ArgumentError(errors.map((e) => e.name).join(','));
  }

  static String? _clean(String? value) {
    final v = value?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }
}

final habitsProvider = NotifierProvider<HabitsController, List<Habit>>(HabitsController.new);

final habitByIdProvider = Provider.family<Habit?, String>((ref, id) {
  for (final h in ref.watch(habitsProvider)) {
    if (h.id == id) return h;
  }
  return null;
});
