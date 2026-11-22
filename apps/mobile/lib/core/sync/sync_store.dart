import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../data/app_database.dart';
import '../data/ids.dart';
import 'sync_codec.dart';

/// Keys of the `sync_meta` table.
abstract final class SyncMetaKey {
  /// Account that owns this workspace. Without it nothing is recorded or synced.
  static const owner = 'owner_user_id';
  static const cursor = 'cursor';
  static const lastSyncedAt = 'last_synced_at';
}

/// One outcome from `POST /sync/push` (docs/SYNC_PROTOCOL.md §2).
class PushOutcome {
  const PushOutcome({
    required this.operationId,
    required this.status,
    this.version,
    this.reason,
    this.serverVersion,
    this.serverDeleted = false,
    this.serverData,
  });

  factory PushOutcome.fromJson(Map<String, dynamic> j) {
    final server = j['server'] as Map<String, dynamic>?;
    return PushOutcome(
      operationId: j['operation_id'] as String,
      status: j['status'] as String,
      version: j['version'] as int?,
      reason: j['reason'] as String?,
      serverVersion: server?['version'] as int?,
      serverDeleted: server?['deleted'] == true,
      serverData: server?['data'] as Map<String, dynamic>?,
    );
  }

  final String operationId;
  final String status;
  final int? version;
  final String? reason;
  final int? serverVersion;
  final bool serverDeleted;
  final Map<String, dynamic>? serverData;
}

/// One change from `GET /sync/pull`.
class PulledChange {
  const PulledChange(this.entityType, this.entityId, this.version, this.deleted, this.data);

  factory PulledChange.fromJson(Map<String, dynamic> j) => PulledChange(
    j['entity_type'] as String,
    j['entity_id'] as String,
    j['version'] as int,
    j['deleted'] == true,
    j['data'] as Map<String, dynamic>?,
  );

  final String entityType;
  final String entityId;
  final int version;
  final bool deleted;
  final Map<String, dynamic>? data;
}

class SyncCounts {
  const SyncCounts({this.pending = 0, this.conflicts = 0, this.failed = 0});

  final int pending;
  final int conflicts;
  final int failed;
}

/// All synchronization reads and writes of one workspace database.
///
/// Repositories call [recordUpsert] / [recordDelete] inside their own transactions, so a
/// local change and its outbox operation are committed together (or not at all).
class SyncStore {
  SyncStore(this.db, {Random? random, DateTime Function()? clock})
    : _random = random ?? Random.secure(),
      _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final Random _random;
  final DateTime Function() _clock;

  static const maxAttempts = 8;

  int get _now => _clock().toUtc().millisecondsSinceEpoch;

  // ---- meta ------------------------------------------------------------------------------

  Future<String?> meta(String key) async =>
      (await (db.select(db.syncMeta)..where((m) => m.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setMeta(String key, String value) =>
      db.into(db.syncMeta).insertOnConflictUpdate(SyncMetaCompanion.insert(key: key, value: value));

  Future<String?> owner() => meta(SyncMetaKey.owner);

  /// Binds the workspace to [userId] once. Returns false if it belongs to someone else.
  Future<bool> bindOwner(String userId) => db.transaction(() async {
    final current = await owner();
    if (current == null) await setMeta(SyncMetaKey.owner, userId);
    return current == null || current == userId;
  });

  Future<int> cursor() async => int.tryParse(await meta(SyncMetaKey.cursor) ?? '') ?? 0;

  Future<DateTime?> lastSyncedAt() async {
    final v = int.tryParse(await meta(SyncMetaKey.lastSyncedAt) ?? '');
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v, isUtc: true);
  }

  // ---- recording (inside repository transactions) ----------------------------------------

  Future<List<OutboxRow>> _opsFor(String type, String id) =>
      (db.select(db.syncOutbox)
            ..where((o) => o.entityType.equals(type) & o.entityId.equals(id))
            ..orderBy([(o) => OrderingTerm.asc(o.seq)]))
          .get();

  Future<int> _tombstoneVersion(String type, String id) async =>
      (await (db.select(
            db.syncTombstones,
          )..where((t) => t.entityType.equals(type) & t.entityId.equals(id))).getSingleOrNull())
          ?.version ??
      0;

  /// Records the current local state of an entity as an upsert. Coalesces with an
  /// unsent pending operation (snapshot semantics). No-op in unowned (guest) workspaces.
  Future<void> recordUpsert(String type, String id, {String? operationId}) async {
    if (await owner() == null) return;
    final snap = await SyncCodec.read(db, type, id);
    if (snap.data == null) return;
    final payload = jsonEncode(snap.data);
    final ops = await _opsFor(type, id);
    if (ops.isNotEmpty) {
      final last = ops.last;
      if (last.status != 'pending' || last.attemptCount == 0) {
        await _rewrite(last, 'upsert', payload);
        return;
      }
      await _insert(type, id, 'upsert', payload, last.baseVersion, operationId);
      return;
    }
    final base = snap.version > 0 ? snap.version : await _tombstoneVersion(type, id);
    await _insert(type, id, 'upsert', payload, base, operationId);
  }

  /// Like [recordUpsert], but only when the entity's content differs from [before]
  /// (a snapshot taken before the write; null = new entity). Timestamps are ignored.
  Future<void> recordUpsertIfChanged(String type, String id, Map<String, Object?>? before) async {
    if (await owner() == null) return;
    final after = (await SyncCodec.read(db, type, id)).data;
    if (before != null && after != null && _sameContent(before, after)) return;
    await recordUpsert(type, id);
  }

  static bool _sameContent(Map<String, Object?> a, Map<String, Object?> b) {
    const ignored = {'created_at', 'updated_at'};
    final keys = {...a.keys, ...b.keys}.difference(ignored);
    return keys.every((k) => a[k] == b[k]);
  }

  /// Records a deletion. Call **before** deleting the row ([knownVersion] = its
  /// server version). Unsent creations are simply dropped.
  Future<void> recordDelete(String type, String id, int knownVersion) async {
    if (await owner() == null) return;
    final ops = await _opsFor(type, id);
    if (ops.isNotEmpty) {
      final last = ops.last;
      final unsent = last.status == 'pending' && last.attemptCount == 0;
      if (unsent && ops.length == 1 && last.baseVersion == 0 && last.opType == 'upsert') {
        await _drop(last); // never reached the server: nothing to delete there
        return;
      }
      if (last.status != 'pending' || unsent) {
        await _rewrite(last, 'delete', null);
        return;
      }
      await _insert(type, id, 'delete', null, last.baseVersion, null);
      return;
    }
    final base = knownVersion > 0 ? knownVersion : await _tombstoneVersion(type, id);
    if (base == 0) return; // never synced: the server has nothing to delete
    await _insert(type, id, 'delete', null, base, null);
  }

  /// Drops unsent operations of children whose parent is being deleted (the server
  /// tombstones synced children itself).
  Future<void> dropChildren(String type, Iterable<String> ids) async {
    for (final id in ids) {
      for (final op in await _opsFor(type, id)) {
        if (op.status == 'pending' && op.attemptCount == 0) await _drop(op);
      }
    }
  }

  Future<void> _insert(
    String type,
    String id,
    String opType,
    String? payload,
    int base,
    String? operationId,
  ) => db
      .into(db.syncOutbox)
      .insert(
        SyncOutboxCompanion.insert(
          operationId: operationId ?? newUuid(),
          entityType: type,
          entityId: id,
          opType: opType,
          payload: Value(payload),
          baseVersion: base,
          createdAt: _now,
        ),
      );

  /// Replaces an unsent (or conflicted) operation's content. A new operation id is used
  /// so a changed payload is never mistaken for an already applied one.
  Future<void> _rewrite(OutboxRow op, String opType, String? payload) async {
    final newId = op.status == 'pending' ? newUuid() : op.operationId;
    await (db.update(db.syncOutbox)..where((o) => o.seq.equals(op.seq))).write(
      SyncOutboxCompanion(
        operationId: Value(newId),
        opType: Value(opType),
        payload: Value(payload),
      ),
    );
    if (op.status != 'pending') {
      // Keep "your version" of an open conflict up to date.
      await (db.update(db.syncConflicts)..where((c) => c.operationId.equals(op.operationId))).write(
        SyncConflictsCompanion(localPayload: Value(payload)),
      );
    }
  }

  Future<void> _drop(OutboxRow op) =>
      (db.delete(db.syncOutbox)..where((o) => o.seq.equals(op.seq))).go();

  // ---- push --------------------------------------------------------------------------------

  /// Due pending operations in creation order. Marks them attempted (they may reach the
  /// server even if the answer is lost), so they are never coalesced afterwards.
  ///
  /// At most one operation per entity per batch: a follow-up operation is sent in the
  /// next round, after the earlier one's new version became its base.
  Future<List<OutboxRow>> takeDue(int limit) => db.transaction(() async {
    final candidates =
        await (db.select(db.syncOutbox)
              ..where((o) => o.status.equals('pending') & o.nextRetryAt.isSmallerOrEqualValue(_now))
              ..orderBy([(o) => OrderingTerm.asc(o.seq)]))
            .get();
    final entities = <String>{};
    final due = <OutboxRow>[];
    for (final op in candidates) {
      if (due.length >= limit) break;
      // Skip later operations of an entity whose earlier operation is still waiting.
      if (!entities.add('${op.entityType}:${op.entityId}')) continue;
      due.add(op);
    }
    for (final op in due) {
      await (db.update(db.syncOutbox)..where((o) => o.seq.equals(op.seq))).write(
        SyncOutboxCompanion(attemptCount: Value(op.attemptCount + 1)),
      );
    }
    return [for (final op in due) op.copyWith(attemptCount: op.attemptCount + 1)];
  });

  /// The user asked to sync (or came back to the app): waiting operations are due now.
  /// Failed and conflicting operations are untouched (they need an explicit choice).
  Future<void> makePendingDue() =>
      (db.update(db.syncOutbox)
            ..where((o) => o.status.equals('pending') & o.nextRetryAt.isBiggerThanValue(0)))
          .write(const SyncOutboxCompanion(nextRetryAt: Value(0)));

  /// Network or server failure: the whole batch waits (backoff with jitter).
  Future<void> deferAll(List<OutboxRow> ops) => db.transaction(() async {
    for (final op in ops) {
      await _scheduleRetry(op, 'unavailable');
    }
  });

  Future<void> _scheduleRetry(OutboxRow op, String reason) async {
    final current = await (db.select(
      db.syncOutbox,
    )..where((o) => o.seq.equals(op.seq))).getSingleOrNull();
    if (current == null) return;
    if (current.attemptCount >= maxAttempts) {
      await _fail(current, 'failed', reason, null);
      return;
    }
    await (db.update(db.syncOutbox)..where((o) => o.seq.equals(op.seq))).write(
      SyncOutboxCompanion(
        nextRetryAt: Value(_now + backoff(current.attemptCount).inMilliseconds),
        lastError: Value(reason),
      ),
    );
  }

  /// 1 s · 2 s · 4 s … capped at 15 min, ±25 % jitter.
  Duration backoff(int attempt) {
    final base = min(900, pow(2, max(0, attempt - 1)).toInt());
    final jitter = 0.75 + _random.nextDouble() * 0.5;
    return Duration(milliseconds: (base * 1000 * jitter).round());
  }

  /// Applies per-operation outcomes in one transaction.
  Future<void> applyOutcomes(List<OutboxRow> sent, List<PushOutcome> outcomes) =>
      db.transaction(() async {
        final byId = {for (final op in sent) op.operationId: op};
        for (final outcome in outcomes) {
          final op = byId[outcome.operationId];
          if (op == null) continue;
          // The user may have deleted or rewritten it meanwhile; act on the stored row.
          final current = await (db.select(
            db.syncOutbox,
          )..where((o) => o.seq.equals(op.seq))).getSingleOrNull();
          switch (outcome.status) {
            case 'applied' || 'already_applied':
              await _applied(op, current, outcome.version ?? 0);
            case 'conflict':
              if (current != null) await _fail(current, 'conflict', outcome.reason, outcome);
            case 'rejected':
              if (current != null) await _fail(current, 'rejected', outcome.reason, outcome);
            default: // retry
              if (current != null) await _scheduleRetry(current, outcome.reason ?? 'retry');
          }
        }
      });

  Future<void> _applied(OutboxRow sent, OutboxRow? current, int version) async {
    if (current != null && current.operationId == sent.operationId) await _drop(current);
    if (version > 0) {
      // Later operations of the same entity were based on the version this one replaced.
      await (db.update(db.syncOutbox)..where(
            (o) =>
                o.entityType.equals(sent.entityType) &
                o.entityId.equals(sent.entityId) &
                o.baseVersion.equals(sent.baseVersion),
          ))
          .write(SyncOutboxCompanion(baseVersion: Value(version)));
    }
    if (sent.opType == 'delete') {
      if (version > 0) await _tombstone(sent.entityType, sent.entityId, version);
    } else if (version > 0) {
      await SyncCodec.setVersion(db, sent.entityType, sent.entityId, version);
    }
  }

  Future<void> _tombstone(String type, String id, int version) => db
      .into(db.syncTombstones)
      .insertOnConflictUpdate(
        SyncTombstonesCompanion.insert(entityType: type, entityId: id, version: version),
      );

  Future<void> _fail(OutboxRow op, String kind, String? reason, PushOutcome? outcome) async {
    await (db.update(db.syncOutbox)..where((o) => o.seq.equals(op.seq))).write(
      SyncOutboxCompanion(
        status: Value(kind == 'conflict' ? 'conflict' : 'failed'),
        lastError: Value(reason),
      ),
    );
    await db
        .into(db.syncConflicts)
        .insertOnConflictUpdate(
          SyncConflictsCompanion.insert(
            operationId: op.operationId,
            entityType: op.entityType,
            entityId: op.entityId,
            kind: kind,
            reason: reason ?? kind,
            localPayload: Value(op.payload),
            serverPayload: Value(
              outcome?.serverData == null ? null : jsonEncode(outcome!.serverData),
            ),
            serverVersion: Value(outcome?.serverVersion),
            serverDeleted: Value(outcome?.serverDeleted ?? false),
            createdAt: _now,
          ),
        );
  }

  // ---- pull -------------------------------------------------------------------------------

  /// Applies one pulled page and stores the new cursor in the same transaction.
  /// Entities with any outbox operation are left alone: local changes win until the
  /// server has judged them (the push answer then carries the server state).
  Future<Set<String>> applyPage(List<PulledChange> changes, int nextCursor) =>
      db.transaction(() async {
        final busy = await _busyKeys();
        final seen = <String>{};
        for (final c in changes) {
          seen.add('${c.entityType}:${c.entityId}');
          if (busy.contains('${c.entityType}:${c.entityId}')) continue;
          if (c.deleted) {
            await SyncCodec.delete(db, c.entityType, c.entityId);
            await _tombstone(c.entityType, c.entityId, c.version);
          } else {
            await SyncCodec.write(db, c.entityType, c.entityId, c.data!, c.version);
          }
        }
        await setMeta(SyncMetaKey.cursor, '$nextCursor');
        return seen;
      });

  Future<Set<String>> _busyKeys() async => {
    for (final op in await db.select(db.syncOutbox).get()) '${op.entityType}:${op.entityId}',
  };

  /// After a full resync: removes synced rows the server no longer has (never rows
  /// with local operations or rows that were never synced).
  Future<void> sweep(Set<String> liveOnServer) => db.transaction(() async {
    final busy = await _busyKeys();
    for (final type in SyncEntity.all.reversed) {
      for (final entry in (await SyncCodec.versions(db, type)).entries) {
        final key = '$type:${entry.key}';
        if (entry.value > 0 && !liveOnServer.contains(key) && !busy.contains(key)) {
          await SyncCodec.delete(db, type, entry.key);
        }
      }
    }
  });

  Future<void> markSynced() => setMeta(SyncMetaKey.lastSyncedAt, '$_now');

  // ---- status -------------------------------------------------------------------------------

  Stream<SyncCounts> watchCounts() => db.select(db.syncOutbox).watch().map(_count);

  Future<SyncCounts> counts() async => _count(await db.select(db.syncOutbox).get());

  static SyncCounts _count(List<OutboxRow> ops) {
    var pending = 0, conflicts = 0, failed = 0;
    for (final op in ops) {
      switch (op.status) {
        case 'pending':
          pending++;
        case 'conflict':
          conflicts++;
        default:
          failed++;
      }
    }
    return SyncCounts(pending: pending, conflicts: conflicts, failed: failed);
  }

  Future<bool> hasDuePending() async =>
      (await (db.select(db.syncOutbox)
                ..where((o) => o.status.equals('pending'))
                ..limit(1))
              .get())
          .isNotEmpty;

  /// Earliest scheduled retry, for the retry timer.
  Future<DateTime?> nextRetryAt() async {
    final rows =
        await (db.select(db.syncOutbox)
              ..where((o) => o.status.equals('pending'))
              ..orderBy([(o) => OrderingTerm.asc(o.nextRetryAt)])
              ..limit(1))
            .get();
    if (rows.isEmpty) return null;
    return DateTime.fromMillisecondsSinceEpoch(rows.single.nextRetryAt, isUtc: true);
  }

  // ---- conflicts ------------------------------------------------------------------------------

  Stream<List<SyncConflictRow>> watchConflicts() =>
      (db.select(db.syncConflicts)..orderBy([(c) => OrderingTerm.asc(c.createdAt)])).watch();

  /// "Keep this device's version": resend with the server's version as base.
  Future<void> keepLocal(SyncConflictRow c) => db.transaction(() async {
    final op = await _opById(c.operationId);
    await (db.delete(db.syncConflicts)..where((x) => x.operationId.equals(c.operationId))).go();
    if (op == null) return;
    final base = c.serverVersion ?? 0;
    final restoring = c.serverDeleted && op.opType == 'upsert';
    if (op.opType == 'delete' && (c.serverDeleted || c.serverVersion == null)) {
      await _drop(op); // already gone on the server
      return;
    }
    await (db.update(db.syncOutbox)..where((o) => o.seq.equals(op.seq))).write(
      SyncOutboxCompanion(
        operationId: Value(newUuid()),
        baseVersion: Value(base),
        status: const Value('pending'),
        attemptCount: const Value(0),
        nextRetryAt: const Value(0),
        lastError: Value(restoring ? 'restore' : null),
      ),
    );
  });

  /// "Use the other version": the server state replaces the local one.
  Future<void> useServer(SyncConflictRow c) => db.transaction(() async {
    final op = await _opById(c.operationId);
    await (db.delete(db.syncConflicts)..where((x) => x.operationId.equals(c.operationId))).go();
    if (op != null) await _drop(op);
    final serverPayload = c.serverPayload;
    if (c.serverDeleted || serverPayload == null || c.serverVersion == null) {
      await SyncCodec.delete(db, c.entityType, c.entityId);
      if (c.serverVersion != null && c.serverVersion! > 0) {
        await _tombstone(c.entityType, c.entityId, c.serverVersion!);
      }
      return;
    }
    final data = jsonDecode(serverPayload) as Map<String, dynamic>;
    final written = await SyncCodec.write(db, c.entityType, c.entityId, data, c.serverVersion!);
    if (!written) await SyncCodec.delete(db, c.entityType, c.entityId);
  });

  /// "Try again" for an operation whose retries ran out (keeps its base version).
  Future<void> retryFailed(SyncConflictRow c) => db.transaction(() async {
    await (db.delete(db.syncConflicts)..where((x) => x.operationId.equals(c.operationId))).go();
    await (db.update(db.syncOutbox)..where((o) => o.operationId.equals(c.operationId))).write(
      const SyncOutboxCompanion(
        status: Value('pending'),
        attemptCount: Value(0),
        nextRetryAt: Value(0),
        lastError: Value(null),
      ),
    );
  });

  Future<OutboxRow?> _opById(String operationId) =>
      (db.select(db.syncOutbox)..where((o) => o.operationId.equals(operationId))).getSingleOrNull();

  // ---- consent-based uploads ---------------------------------------------------------------

  /// Rows that exist only on this device: never synced and without an operation
  /// (e.g. created before Phase 05). They are uploaded only with the user's consent.
  Future<Map<String, List<String>>> unsyncedRows() async {
    final busy = await _busyKeys();
    return {
      for (final type in SyncEntity.all)
        type: [
          for (final e in (await SyncCodec.versions(db, type)).entries)
            if (e.value == 0 && !busy.contains('$type:${e.key}')) e.key,
        ],
    };
  }

  /// Enqueues uploads for [rows] (parents first). Deterministic operation ids make a
  /// repeated or resumed upload idempotent on the server.
  Future<int> enqueueUploads(Map<String, List<String>> rows, String userId) =>
      db.transaction(() async {
        var count = 0;
        for (final type in SyncEntity.all) {
          for (final id in rows[type] ?? const <String>[]) {
            if ((await _opsFor(type, id)).isNotEmpty) continue;
            await recordUpsert(type, id, operationId: uuid5(uploadNamespace, '$userId:$type:$id'));
            count++;
          }
        }
        return count;
      });

  static const uploadNamespace = 'b5d0e4a2-3c1f-4e8b-9f6a-2d7c1e0b9a31';
}
