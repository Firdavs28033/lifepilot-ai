import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/core/sync/sync_store.dart';
import 'package:lifepilot/features/sync/data/sync_api.dart';

/// In-memory server implementing the protocol rules of docs/CONFLICT_RESOLUTION.md §1
/// (per account, revisions, tombstones, idempotency). The real backend is covered by
/// the Python test-suite; this lets mobile tests run several devices without a network.
class FakeSyncServer {
  final Map<String, _Account> _accounts = {};
  final Set<String> revokedTokens = {};

  /// Simulates no connectivity for every client.
  bool offline = false;

  _Account _of(String token) {
    if (offline) throw const ApiException(ApiFailureKind.network);
    if (revokedTokens.contains(token)) {
      throw const ApiException(ApiFailureKind.client, statusCode: 401, code: 'session_revoked');
    }
    // Tokens look like "<userId>:<anything>" in tests.
    return _accounts.putIfAbsent(token.split(':').first, _Account.new);
  }

  /// Live rows of [userId]: `type:id` → data.
  Map<String, Map<String, dynamic>> live(String userId) => {
    for (final e in (_accounts[userId]?.rows ?? {}).entries)
      if (!e.value.deleted) e.key: e.value.data!,
  };

  List<PushOutcome> push(String token, List<OutboxRow> ops) {
    final a = _of(token);
    return [for (final op in ops) a.apply(op)];
  }

  PulledPage pull(String token, int cursor, int limit) {
    final a = _of(token);
    final rows = a.rows.entries.where((e) => e.value.version > cursor).toList()
      ..sort((x, y) => x.value.version.compareTo(y.value.version));
    final page = rows.take(limit).toList();
    return PulledPage(
      changes: [
        for (final e in page)
          PulledChange(
            e.key.split(':').first,
            e.key.split(':').last,
            e.value.version,
            e.value.deleted,
            e.value.deleted ? null : e.value.data,
          ),
      ],
      nextCursor: page.isEmpty ? cursor : page.last.value.version,
      hasMore: rows.length > limit,
    );
  }

  /// Account deletion: everything goes, tokens stop working.
  void deleteAccount(String userId) {
    _accounts.remove(userId);
  }
}

class _Row {
  _Row(this.version, this.data);

  int version;
  Map<String, dynamic>? data;
  bool deleted = false;
}

class _Account {
  final Map<String, _Row> rows = {};
  final Map<String, int> applied = {};
  int revision = 0;

  static const _ignored = {'created_at', 'updated_at', 'completed_at', 'recorded_at'};

  bool _same(Map<String, dynamic>? a, Map<String, dynamic>? b) {
    if (a == null || b == null) return false;
    final keys = {...a.keys, ...b.keys}.difference(_ignored);
    return keys.every((k) => a[k] == b[k]);
  }

  PushOutcome apply(OutboxRow op) {
    PushOutcome out(String status, {int? version, String? reason, _Row? server}) => PushOutcome(
      operationId: op.operationId,
      status: status,
      version: version,
      reason: reason,
      serverVersion: server?.version,
      serverDeleted: server?.deleted ?? false,
      serverData: server == null || server.deleted ? null : server.data,
    );
    final done = applied[op.operationId];
    if (done != null) return out('already_applied', version: done);
    final key = '${op.entityType}:${op.entityId}';
    final row = rows[key];
    int version;
    if (op.opType == 'delete') {
      if (row == null) {
        version = 0;
      } else if (row.deleted) {
        version = row.version;
      } else if (row.version != op.baseVersion) {
        return out('conflict', reason: 'version_mismatch', server: row);
      } else {
        // Cascade like the server: children of goals/habits become tombstones.
        final parentField = switch (op.entityType) {
          'goal' => ('milestone', 'goal_id'),
          'habit' => ('habit_record', 'habit_id'),
          _ => null,
        };
        if (parentField != null) {
          for (final e in rows.entries) {
            if (e.key.startsWith('${parentField.$1}:') &&
                !e.value.deleted &&
                e.value.data?[parentField.$2] == op.entityId) {
              e.value
                ..deleted = true
                ..version = ++revision;
            }
          }
        }
        row
          ..deleted = true
          ..version = ++revision;
        version = row.version;
      }
    } else {
      final data = _decode(op.payload!);
      if (row == null) {
        if (op.baseVersion != 0) return out('conflict', reason: 'deleted');
        rows[key] = _Row(++revision, data);
        version = revision;
      } else if (row.deleted) {
        if (row.version != op.baseVersion) return out('conflict', reason: 'deleted', server: row);
        row
          ..deleted = false
          ..data = data
          ..version = ++revision;
        version = row.version;
      } else if (row.version != op.baseVersion) {
        if (_same(row.data, data)) {
          version = row.version;
        } else {
          return out(
            'conflict',
            reason: op.baseVersion == 0 ? 'exists' : 'version_mismatch',
            server: row,
          );
        }
      } else {
        row
          ..data = data
          ..version = ++revision;
        version = row.version;
      }
    }
    applied[op.operationId] = version;
    return out('applied', version: version);
  }

  static Map<String, dynamic> _decode(String json) =>
      Map<String, dynamic>.from(jsonDecode(json) as Map);
}

/// A [SyncApi] backed by [FakeSyncServer] (no HTTP).
class FakeSyncApi extends SyncApi {
  FakeSyncApi(this.server) : super(ApiClient(Dio()));

  final FakeSyncServer server;
  int pushes = 0;
  int pulls = 0;

  @override
  Future<List<PushOutcome>> push(String token, List<OutboxRow> ops) async {
    pushes++;
    return server.push(token, ops);
  }

  @override
  Future<PulledPage> pull(String token, int cursor, {int limit = 200}) async {
    pulls++;
    return server.pull(token, cursor, limit);
  }
}
