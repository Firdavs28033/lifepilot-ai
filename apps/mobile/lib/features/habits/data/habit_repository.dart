import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/app_database.dart';
import '../../../core/data/db_codec.dart';
import '../../../core/data/ids.dart';
import '../../../core/sync/sync_codec.dart';
import '../../../core/sync/sync_store.dart';
import '../domain/habit.dart';

/// Habit storage contract. A habit is stored with its explicit daily records;
/// a day without a record is "not recorded" and is never stored as missed.
abstract interface class HabitRepository {
  /// All habits with their records; emits after every change to either table.
  Stream<List<Habit>> watchAll();

  Future<List<Habit>> fetchAll();

  /// Inserts or updates the habit row only (records are written by [setRecord]).
  Future<void> upsert(Habit habit);

  /// Records [mark] for [day], or removes the record when [mark] is null.
  /// At most one record exists per habit and day (unique key).
  Future<void> setRecord(String habitId, DateTime day, HabitMark? mark, {required DateTime at});

  /// Deletes the habit; its records are removed by `ON DELETE CASCADE`.
  Future<void> delete(String id);
}

class DriftHabitRepository implements HabitRepository {
  DriftHabitRepository(this._db) : _sync = SyncStore(_db);

  final AppDatabase _db;
  final SyncStore _sync;

  JoinedSelectStatement<HasResultSet, dynamic> _joined() =>
      _db.select(_db.habits).join([
          leftOuterJoin(_db.habitRecords, _db.habitRecords.habitId.equalsExp(_db.habits.id)),
        ])
        ..where(_db.habits.status.equals('active'))
        ..orderBy([OrderingTerm.asc(_db.habits.createdAt)]);

  @override
  Stream<List<Habit>> watchAll() => _joined().watch().map(_group);

  @override
  Future<List<Habit>> fetchAll() => _joined().get().then(_group);

  @override
  Future<void> upsert(Habit habit) => _db.transaction(() async {
    final now = DateTime.now();
    final before = (await SyncCodec.read(_db, SyncEntity.habit, habit.id)).data;
    await _db
        .into(_db.habits)
        .insertOnConflictUpdate(
          HabitsCompanion.insert(
            id: habit.id,
            title: habit.name,
            description: Value(habit.note),
            scheduleMask: weekdaysToMask(habit.weekdays),
            startDate: DbCodec.date(habit.createdOn),
            createdAt: DbCodec.instant(habit.createdAt ?? now),
            updatedAt: DbCodec.instant(habit.updatedAt ?? now),
          ),
        );
    await _sync.recordUpsertIfChanged(SyncEntity.habit, habit.id, before);
  });

  @override
  Future<void> setRecord(String habitId, DateTime day, HabitMark? mark, {required DateTime at}) =>
      _db.transaction(() async {
        final date = DbCodec.date(day);
        // Same id for the same habit and day on every device (docs/CONFLICT_RESOLUTION.md §2).
        final id = habitRecordId(habitId, date);
        if (mark == null) {
          final known = await SyncCodec.read(_db, SyncEntity.habitRecord, id);
          if (known.data != null) {
            await _sync.recordDelete(SyncEntity.habitRecord, id, known.version);
          }
          await (_db.delete(
            _db.habitRecords,
          )..where((r) => r.habitId.equals(habitId) & r.recordDate.equals(date))).go();
          return;
        }
        final before = (await SyncCodec.read(_db, SyncEntity.habitRecord, id)).data;
        await _db
            .into(_db.habitRecords)
            .insert(
              HabitRecordsCompanion.insert(
                id: id,
                habitId: habitId,
                recordDate: date,
                status: mark.name,
                recordedAt: DbCodec.instant(at),
              ),
              // Same habit + day: update the existing record (keeps its id).
              onConflict: DoUpdate(
                (_) => HabitRecordsCompanion(
                  status: Value(mark.name),
                  recordedAt: Value(DbCodec.instant(at)),
                ),
                target: [_db.habitRecords.habitId, _db.habitRecords.recordDate],
              ),
            );
        await _sync.recordUpsertIfChanged(SyncEntity.habitRecord, id, before);
      });

  @override
  Future<void> delete(String id) => _db.transaction(() async {
    final known = await SyncCodec.read(_db, SyncEntity.habit, id);
    final records = await (_db.select(_db.habitRecords)..where((r) => r.habitId.equals(id))).get();
    await _sync.dropChildren(SyncEntity.habitRecord, [for (final r in records) r.id]);
    if (known.data != null) await _sync.recordDelete(SyncEntity.habit, id, known.version);
    await (_db.delete(_db.habits)..where((h) => h.id.equals(id))).go();
  });

  List<Habit> _group(List<TypedResult> rows) {
    final order = <String>[];
    final habits = <String, HabitRow>{};
    final marks = <String, Map<DateTime, HabitMark>>{};
    for (final row in rows) {
      final h = row.readTable(_db.habits);
      if (!habits.containsKey(h.id)) {
        habits[h.id] = h;
        order.add(h.id);
        marks[h.id] = {};
      }
      final r = row.readTableOrNull(_db.habitRecords);
      if (r != null) {
        marks[h.id]![DbCodec.parseDate(r.recordDate)] = HabitMark.values.byName(r.status);
      }
    }
    return [
      for (final id in order)
        Habit(
          id: id,
          name: habits[id]!.title,
          note: habits[id]!.description,
          weekdays: Set.unmodifiable(maskToWeekdays(habits[id]!.scheduleMask)),
          createdOn: DbCodec.parseDate(habits[id]!.startDate),
          marks: Map.unmodifiable(marks[id]!),
          createdAt: DbCodec.parseInstant(habits[id]!.createdAt),
          updatedAt: DbCodec.parseInstant(habits[id]!.updatedAt),
        ),
    ];
  }
}

/// Weekdays 1 (Monday) … 7 (Sunday) ↔ bitmask (bit 0 = Monday).
int weekdaysToMask(Set<int> weekdays) => weekdays.fold(0, (mask, d) => mask | (1 << (d - 1)));

Set<int> maskToWeekdays(int mask) => {
  for (var d = 1; d <= 7; d++)
    if (mask & (1 << (d - 1)) != 0) d,
};

final habitRepositoryProvider = Provider<HabitRepository>(
  (ref) => DriftHabitRepository(ref.watch(appDatabaseProvider)),
);
