import 'dart:convert';

import '../../../core/data/app_database.dart';
import '../../../core/network/api_client.dart';
import '../../../core/sync/sync_store.dart';

/// `POST /sync/push` and `GET /sync/pull` (docs/SYNC_PROTOCOL.md). Every call carries the
/// bearer token explicitly, captured for one account by the engine.
class SyncApi {
  SyncApi(this._client);

  final ApiClient _client;

  static const protocol = 1;

  Map<String, String> _auth(String token) => {'Authorization': 'Bearer $token'};

  Future<List<PushOutcome>> push(String token, List<OutboxRow> ops) async {
    final res = await _client.sendJson(
      'POST',
      '/api/v1/sync/push',
      headers: _auth(token),
      body: {
        'protocol': protocol,
        'operations': [
          for (final op in ops)
            {
              'operation_id': op.operationId,
              'entity_type': op.entityType,
              'entity_id': op.entityId,
              'op': op.opType,
              'base_version': op.baseVersion,
              if (op.payload != null) 'data': jsonDecode(op.payload!),
            },
        ],
      },
    );
    return [
      for (final r in res.data['results'] as List<Object?>)
        PushOutcome.fromJson(r! as Map<String, dynamic>),
    ];
  }

  Future<PulledPage> pull(String token, int cursor, {int limit = 200}) async {
    final res = await _client.sendJson(
      'GET',
      '/api/v1/sync/pull?cursor=$cursor&limit=$limit',
      headers: _auth(token),
    );
    return PulledPage(
      changes: [
        for (final c in res.data['changes'] as List<Object?>)
          PulledChange.fromJson(c! as Map<String, dynamic>),
      ],
      nextCursor: res.data['next_cursor'] as int,
      hasMore: res.data['has_more'] == true,
    );
  }
}

class PulledPage {
  const PulledPage({required this.changes, required this.nextCursor, required this.hasMore});

  final List<PulledChange> changes;
  final int nextCursor;
  final bool hasMore;
}
