import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/data/ids.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/core/sync/sync_codec.dart';
import 'package:lifepilot/core/sync/sync_store.dart';
import 'package:lifepilot/features/goals/data/goal_repository.dart';
import 'package:lifepilot/features/goals/domain/goal.dart';
import 'package:lifepilot/features/habits/data/habit_repository.dart';
import 'package:lifepilot/features/habits/domain/habit.dart';
import 'package:lifepilot/features/planner/data/task_repository.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';
import 'package:lifepilot/features/sync/application/sync_engine.dart';
import 'package:lifepilot/features/sync/data/sync_api.dart';

import '../../helpers/fake_sync_server.dart';

/// One simulated device: its own SQLite workspace, outbox and engine.
class Device {
  Device(this.server, this.userId, {AppDatabase? db, DateTime Function()? clock})
    : db = db ?? AppDatabase(NativeDatabase.memory()),
      now = clock ?? DateTime.now {
    store = SyncStore(this.db, clock: now);
    api = FakeSyncApi(server);
    addTearDown(this.db.close);
  }

  final FakeSyncServer server;
  final String userId;
  final AppDatabase db;
  final DateTime Function() now;
  late final SyncStore store;
  late FakeSyncApi api;
  bool current = true;
  String? tokenOverride;

  TaskRepository get tasks => DriftTaskRepository(db);
  GoalRepository get goals => DriftGoalRepository(db);
  HabitRepository get habits => DriftHabitRepository(db);

  Future<void> own() async => expect(await store.bindOwner(userId), isTrue);

  SyncEngine engine({SyncApi? using}) => SyncEngine(
    store: store,
    api: using ?? api,
    isCurrent: () => current,
    token: ({required bool refresh}) async => tokenOverride ?? '$userId:token',
  );

  Future<SyncRunResult> sync() => engine().run();

  Future<List<OutboxRow>> outbox() => db.select(db.syncOutbox).get();
}

PlannerTask task(String id, String title) =>
    PlannerTask(id: id, title: title, start: DateTime(2026, 11, 21, 9));

/// Simulates a lost response: the server applies the push, the device never hears back.
class _LostResponseApi extends FakeSyncApi {
  _LostResponseApi(super.server);

  @override
  Future<List<PushOutcome>> push(String token, List<OutboxRow> ops) async {
    server.push(token, ops);
    throw const ApiException(ApiFailureKind.timeout);
  }
}

/// Flips the device's context (logout / account switch) while a request is in flight.
class _SwitchDuringPushApi extends FakeSyncApi {
  _SwitchDuringPushApi(super.server, this.onPush);

  final void Function() onPush;

  @override
  Future<List<PushOutcome>> push(String token, List<OutboxRow> ops) async {
    final result = await super.push(token, ops);
    onPush();
    return result;
  }
}

/// Answers every operation with `retry`.
class _RetryApi extends FakeSyncApi {
  _RetryApi(super.server);

  @override
  Future<List<PushOutcome>> push(String token, List<OutboxRow> ops) async => [
    for (final op in ops)
      PushOutcome(operationId: op.operationId, status: 'retry', reason: 'parent_missing'),
  ];
}

void main() {
  late FakeSyncServer server;
  setUp(() => server = FakeSyncServer());

  group('outbox', () {
    test('a change and its operation commit together', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'Write report'));
      final ops = await d.outbox();
      expect(ops.single.entityId, 't1');
      expect(ops.single.opType, 'upsert');
      expect(ops.single.baseVersion, 0);
      // A failing write (title violates the CHECK) leaves neither row nor operation.
      await expectLater(d.tasks.upsert(task('t2', '   ')), throwsA(anything));
      expect(await d.outbox(), hasLength(1));
      expect((await d.tasks.fetchAll()).map((t) => t.id), ['t1']);
    });

    test('guest (unowned) workspaces record nothing', () async {
      final d = Device(server, 'u1');
      await d.tasks.upsert(task('t1', 'Guest task'));
      await d.habits.setRecord('h-missing', DateTime(2026, 11, 21), null, at: DateTime.now());
      expect(await d.outbox(), isEmpty);
    });

    test('operations survive closing and reopening the database', () async {
      final dir = Directory.systemTemp.createTempSync('lp_outbox');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/ws.sqlite');
      var db = AppDatabase(NativeDatabase(file));
      await SyncStore(db).bindOwner('u1');
      await DriftTaskRepository(db).upsert(task('t1', 'Persisted'));
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect((await db.select(db.syncOutbox).get()).single.entityId, 't1');
    });

    test('unsent edits coalesce; an unsent creation deleted again leaves nothing', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'First'));
      await d.tasks.upsert(task('t1', 'Second'));
      final ops = await d.outbox();
      expect(ops, hasLength(1));
      expect(ops.single.payload, contains('Second'));
      await d.tasks.delete('t1');
      expect(await d.outbox(), isEmpty);
    });

    test('saving unchanged content records nothing new', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'Same'));
      await d.sync();
      final stored = (await d.tasks.fetchAll()).single;
      await d.tasks.upsert(stored.copyWith(updatedAt: DateTime.now()));
      expect(await d.outbox(), isEmpty);
    });
  });

  group('push and pull', () {
    test('offline creation syncs after reconnect; versions are kept locally', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'Offline task'));
      server.offline = true;
      expect(await d.sync(), SyncRunResult.offline);
      expect(await d.outbox(), hasLength(1)); // nothing lost
      expect(await d.store.lastSyncedAt(), isNull); // never "synced" while offline
      server.offline = false;
      await d.db.customStatement('UPDATE sync_outbox SET next_retry_at = 0');
      expect(await d.sync(), SyncRunResult.synced);
      expect(await d.outbox(), isEmpty);
      expect(server.live('u1').keys, ['task:t1']);
      expect((await SyncCodec.read(d.db, 'task', 't1')).version, greaterThan(0));
      expect(await d.store.lastSyncedAt(), isNotNull);
    });

    test('"Sync now" sends operations waiting in retry backoff at once', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'Waiting'));
      server.offline = true;
      await d.sync();
      expect((await d.outbox()).single.nextRetryAt, greaterThan(0));
      server.offline = false;
      expect(await d.sync(), SyncRunResult.pending); // automatic run respects the backoff
      await d.store.makePendingDue();
      expect(await d.sync(), SyncRunResult.synced);
      expect(server.live('u1').keys, ['task:t1']);
    });

    test('a lost response is resent with the same id and applied once', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'Once'));
      expect(await d.engine(using: _LostResponseApi(server)).run(), SyncRunResult.offline);
      await d.db.customStatement('UPDATE sync_outbox SET next_retry_at = 0');
      expect(await d.sync(), SyncRunResult.synced);
      expect(server.live('u1'), hasLength(1));
      expect(await d.outbox(), isEmpty);
    });

    test('an edit made while the previous one was unanswered is chained, not a conflict', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'v1'));
      await d.sync();
      await d.tasks.upsert((await d.tasks.fetchAll()).single.copyWith(title: 'v2'));
      // v2 reaches the server but the answer is lost…
      expect(await d.engine(using: _LostResponseApi(server)).run(), SyncRunResult.offline);
      // …and the user edits again: a second operation with the same (old) base.
      await d.tasks.upsert((await d.tasks.fetchAll()).single.copyWith(title: 'v3'));
      expect(await d.outbox(), hasLength(2));
      await d.db.customStatement('UPDATE sync_outbox SET next_retry_at = 0');
      expect(await d.sync(), SyncRunResult.synced);
      expect(await d.db.select(d.db.syncConflicts).get(), isEmpty);
      expect(server.live('u1')['task:t1']!['title'], 'v3');
    });

    test('retryable outcomes back off and fail visibly after the limit', () async {
      var clock = DateTime.utc(2026, 11, 21, 9);
      final d = Device(server, 'u1', clock: () => clock);
      await d.own();
      await d.tasks.upsert(task('t1', 'Retry me'));
      final retrying = d.engine(using: _RetryApi(server));
      expect(await retrying.run(), SyncRunResult.pending);
      final op = (await d.outbox()).single;
      expect(op.attemptCount, 1);
      expect(op.nextRetryAt, greaterThan(clock.millisecondsSinceEpoch));
      for (var i = 0; i < SyncStore.maxAttempts; i++) {
        clock = clock.add(const Duration(hours: 1));
        await retrying.run();
      }
      final failed = (await d.outbox()).single;
      expect(failed.status, 'failed');
      final conflict = (await d.db.select(d.db.syncConflicts).get()).single;
      expect(conflict.kind, 'failed');
      expect((await d.tasks.fetchAll()).single.title, 'Retry me'); // local data kept
    });

    test('a failed pull page writes nothing and keeps the cursor', () async {
      final d = Device(server, 'u1');
      await d.own();
      await expectLater(
        d.store.applyPage([
          const PulledChange('task', 'ok', 1, false, {
            'title': 'Fine',
            'scheduled_date': '2026-11-21',
            'start_minute': 60,
            'priority': 'low',
            'category': 'work',
            'status': 'open',
          }),
          const PulledChange('task', 'broken', 2, false, {'title': 'No date'}),
        ], 2),
        throwsA(anything),
      );
      expect(await d.tasks.fetchAll(), isEmpty);
      expect(await d.store.cursor(), 0);
    });

    test('expired session stops the run without losing operations', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'Kept'));
      server.revokedTokens.add('u1:token');
      expect(await d.sync(), SyncRunResult.authRequired);
      expect(await d.outbox(), hasLength(1));
      expect(server.live('u1'), isEmpty);
    });

    test('logout or account switch during a request: answers are not written', () async {
      final d = Device(server, 'u1');
      await d.own();
      await d.tasks.upsert(task('t1', 'In flight'));
      final api = _SwitchDuringPushApi(server, () => d.current = false);
      expect(await d.engine(using: api).run(), SyncRunResult.cancelled);
      expect(await d.outbox(), hasLength(1)); // resent (same id) at the next sign-in
      expect((await SyncCodec.read(d.db, 'task', 't1')).version, 0);
    });
  });

  group('multi-device scenarios', () {
    test('A: offline task on device A appears on device B', () async {
      final a = Device(server, 'u1'), b = Device(server, 'u1');
      await a.own();
      await b.own();
      await a.tasks.upsert(task('t1', 'From A'));
      await a.sync();
      await b.sync();
      expect((await b.tasks.fetchAll()).single.title, 'From A');
      expect(await b.outbox(), isEmpty); // pulled rows are not echoed back
    });

    test('B: concurrent edits conflict; nothing is lost; the user decides', () async {
      final a = Device(server, 'u1'), b = Device(server, 'u1');
      await a.own();
      await b.own();
      await a.tasks.upsert(task('t1', 'Original'));
      await a.sync();
      await b.sync();
      await a.tasks.upsert((await a.tasks.fetchAll()).single.copyWith(title: 'A edit'));
      await b.tasks.upsert((await b.tasks.fetchAll()).single.copyWith(title: 'B edit'));
      await a.sync();
      expect(await b.sync(), SyncRunResult.pending);
      final conflict = (await b.db.select(b.db.syncConflicts).get()).single;
      expect(conflict.reason, 'version_mismatch');
      expect(conflict.serverPayload, contains('A edit'));
      // Pull did not overwrite B's unsynced edit.
      expect((await b.tasks.fetchAll()).single.title, 'B edit');
      await b.store.keepLocal(conflict);
      expect(await b.sync(), SyncRunResult.synced);
      await a.sync();
      expect((await a.tasks.fetchAll()).single.title, 'B edit');
    });

    test('B2: "use the other version" adopts the server state', () async {
      final a = Device(server, 'u1'), b = Device(server, 'u1');
      await a.own();
      await b.own();
      await a.tasks.upsert(task('t1', 'Original'));
      await a.sync();
      await b.sync();
      await a.tasks.upsert((await a.tasks.fetchAll()).single.copyWith(title: 'A edit'));
      await b.tasks.upsert((await b.tasks.fetchAll()).single.copyWith(title: 'B edit'));
      await a.sync();
      await b.sync();
      await b.store.useServer((await b.db.select(b.db.syncConflicts).get()).single);
      expect((await b.tasks.fetchAll()).single.title, 'A edit');
      expect(await b.sync(), SyncRunResult.synced);
    });

    test('C: a deletion propagates and an offline edit cannot resurrect it', () async {
      final a = Device(server, 'u1'), b = Device(server, 'u1');
      await a.own();
      await b.own();
      await a.tasks.upsert(task('t1', 'Doomed'));
      await a.sync();
      await b.sync();
      await a.tasks.delete('t1');
      await a.sync();
      await b.tasks.upsert((await b.tasks.fetchAll()).single.copyWith(title: 'Offline edit'));
      expect(await b.sync(), SyncRunResult.pending);
      final conflict = (await b.db.select(b.db.syncConflicts).get()).single;
      expect(conflict.reason, 'deleted');
      expect(conflict.serverDeleted, isTrue);
      expect(server.live('u1'), isEmpty); // not resurrected
      await b.store.useServer(conflict);
      expect(await b.tasks.fetchAll(), isEmpty);
      expect(await b.sync(), SyncRunResult.synced);
    });

    test('C2: a third device that was offline the whole time just receives the deletion', () async {
      final a = Device(server, 'u1'), c = Device(server, 'u1');
      await a.own();
      await c.own();
      await a.tasks.upsert(task('t1', 'Short-lived'));
      await a.sync();
      await c.sync();
      await a.tasks.delete('t1');
      await a.sync();
      await c.sync();
      expect(await c.tasks.fetchAll(), isEmpty);
    });

    test('D: two accounts on one device never share a workspace or operations', () async {
      final work = Device(server, 'u1');
      await work.own();
      await work.tasks.upsert(task('t1', 'U1 private'));
      // Another account can never take over this workspace…
      expect(await work.store.bindOwner('u2'), isFalse);
      // …and a second account's own workspace starts empty.
      final other = Device(server, 'u2');
      await other.own();
      await other.sync();
      expect(await other.tasks.fetchAll(), isEmpty);
      await work.sync();
      expect(server.live('u2'), isEmpty);
      expect(server.live('u1').keys, ['task:t1']);
    });

    test('E: after account deletion a stale device cannot restore data', () async {
      final stale = Device(server, 'u1');
      await stale.own();
      await stale.tasks.upsert(task('t1', 'Old'));
      await stale.sync();
      server.deleteAccount('u1');
      server.revokedTokens.add('u1:token');
      await stale.tasks.upsert(task('t2', 'Restore attempt'));
      expect(await stale.sync(), SyncRunResult.authRequired);
      expect(server.live('u1'), isEmpty);
    });
  });

  group('related entities', () {
    test('goals with milestones sync; deleting the goal removes milestones elsewhere', () async {
      final a = Device(server, 'u1'), b = Device(server, 'u1');
      await a.own();
      await b.own();
      await a.goals.upsert(
        const Goal(
          id: 'g1',
          title: 'Marathon',
          category: GoalCategory.health,
          milestones: [
            Milestone(id: 'm1', title: '5 km'),
            Milestone(id: 'm2', title: '10 km', sortOrder: 1),
          ],
        ),
      );
      expect((await a.outbox()).map((o) => o.entityType), ['goal', 'milestone', 'milestone']);
      await a.sync();
      await b.sync();
      expect((await b.goals.fetchAll()).single.milestones.map((m) => m.title), ['5 km', '10 km']);
      // Editing one milestone sends one operation.
      final g = (await a.goals.fetchAll()).single;
      await a.goals.upsert(
        g.copyWith(milestones: [g.milestones.first.copyWith(done: true), g.milestones.last]),
      );
      expect((await a.outbox()).single.entityId, 'm1');
      await a.sync();
      await a.goals.delete('g1');
      expect((await a.outbox()).single.entityType, 'goal');
      await a.sync();
      await b.sync();
      expect(await b.goals.fetchAll(), isEmpty);
      expect(await b.db.select(b.db.goalMilestones).get(), isEmpty);
    });

    test('habit check-ins on two devices are one record: no double counting', () async {
      final a = Device(server, 'u1'), b = Device(server, 'u1');
      await a.own();
      await b.own();
      final today = DateTime(2026, 11, 21);
      final habit = Habit(
        id: 'h1',
        name: 'Read',
        weekdays: const {1, 2, 3, 4, 5, 6, 7},
        createdOn: DateTime(2026, 11, 1),
      );
      await a.habits.upsert(habit);
      await a.sync();
      await b.sync();
      await a.habits.setRecord('h1', today, HabitMark.done, at: DateTime.now());
      await b.habits.setRecord('h1', today, HabitMark.done, at: DateTime.now());
      expect((await a.outbox()).last.entityId, habitRecordId('h1', '2026-11-21'));
      await a.sync();
      expect(await b.sync(), SyncRunResult.synced); // same status: merged, not a conflict
      await a.sync();
      for (final d in [a, b]) {
        expect(await d.db.select(d.db.habitRecords).get(), hasLength(1));
        final h = (await d.habits.fetchAll()).single;
        expect(h.currentStreak(today), 1);
      }
      // Unmark on A, re-mark later: the tombstone version lets it come back.
      await a.habits.setRecord('h1', today, null, at: DateTime.now());
      await a.sync();
      await a.habits.setRecord('h1', today, HabitMark.done, at: DateTime.now());
      expect(await a.sync(), SyncRunResult.synced);
      await b.sync();
      expect((await b.habits.fetchAll()).single.marks, hasLength(1));
    });
  });

  test('upload of never-synced rows is explicit and idempotent', () async {
    final d = Device(server, 'u1');
    await d.tasks.upsert(task('t1', 'Before sync existed')); // unowned: not recorded
    await d.own();
    expect((await d.store.unsyncedRows())['task'], ['t1']);
    final rows = await d.store.unsyncedRows();
    expect(await d.store.enqueueUploads(rows, 'u1'), 1);
    expect(await d.store.enqueueUploads(rows, 'u1'), 0); // already queued
    await d.sync();
    expect(server.live('u1').keys, ['task:t1']);
    expect((await d.store.unsyncedRows())['task'], isEmpty);
  });
}
