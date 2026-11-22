import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../account/account.dart';
import '../domain/ai_models.dart';

/// `/api/v1/ai/*` (docs/AI_ENGINE_ARCHITECTURE.md). All requests use the authenticated
/// client; the app never talks to an AI provider directly and holds no AI credentials.
class AiApi {
  AiApi(this._client);

  final ApiClient _client;

  Future<AiStatus> status() async =>
      AiStatus.fromJson((await _client.sendJson('GET', '/api/v1/ai/status')).data);

  Future<AiPreferences> preferences() async =>
      AiPreferences.fromJson((await _client.sendJson('GET', '/api/v1/ai/preferences')).data);

  Future<AiPreferences> updatePreferences(Map<String, Object?> changes) async =>
      AiPreferences.fromJson(
        (await _client.sendJson('PATCH', '/api/v1/ai/preferences', body: changes)).data,
      );

  Future<AiChatReply> chat({
    required String message,
    required String language,
    String? conversationId,
    String? timezone,
  }) async {
    final res = await _client.sendJson(
      'POST',
      '/api/v1/ai/chat',
      body: {
        'message': message,
        'language': language,
        'conversation_id': ?conversationId,
        'timezone': ?timezone,
      },
    );
    return AiChatReply(
      conversationId: res.data['conversation_id'] as String,
      message: AiChatMessage.fromJson(res.data['message'] as Map<String, dynamic>),
      proposals: _proposals(res.data['proposals']),
    );
  }

  Future<List<AiConversation>> conversations() async {
    final res = await _client.sendJson('GET', '/api/v1/ai/conversations');
    return [
      for (final c in res.raw as List<Object?>) AiConversation.fromJson(c! as Map<String, dynamic>),
    ];
  }

  Future<List<AiChatMessage>> messages(String conversationId) async {
    final res = await _client.sendJson('GET', '/api/v1/ai/conversations/$conversationId');
    return [
      for (final m in res.data['messages'] as List<Object?>)
        AiChatMessage.fromJson(m! as Map<String, dynamic>),
    ];
  }

  Future<void> deleteConversation(String id) =>
      _client.sendJson('DELETE', '/api/v1/ai/conversations/$id');

  Future<AiReview> generateReview({
    required String type,
    required String language,
    String? timezone,
    bool force = false,
  }) async => AiReview.fromJson(
    (await _client.sendJson(
      'POST',
      '/api/v1/ai/reviews/generate',
      body: {'review_type': type, 'language': language, 'timezone': ?timezone, 'force': force},
    )).data,
  );

  Future<List<AiReview>> reviews() async {
    final res = await _client.sendJson('GET', '/api/v1/ai/reviews');
    return [
      for (final r in res.raw as List<Object?>) AiReview.fromJson(r! as Map<String, dynamic>),
    ];
  }

  Future<AiPlan> plan({
    required DateTime day,
    required int availableFrom,
    required int availableTo,
    required String language,
  }) async {
    final res = await _client.sendJson(
      'POST',
      '/api/v1/ai/plans/propose',
      body: {
        'date': _date(day),
        'available_from': availableFrom,
        'available_to': availableTo,
        'language': language,
      },
    );
    return AiPlan(
      summary: res.data['summary'] as String,
      proposals: _proposals(res.data['proposals']),
      rejectedCount: (res.data['rejected'] as List<Object?>).length,
    );
  }

  Future<AiPlan> decomposeGoal({required String goalId, required String language}) async {
    final res = await _client.sendJson(
      'POST',
      '/api/v1/ai/goals/decompose',
      body: {'goal_id': goalId, 'language': language},
    );
    return AiPlan(
      summary: res.data['summary'] as String,
      proposals: _proposals(res.data['proposals']),
      rejectedCount: 0,
    );
  }

  static String _zone(String? timezone) =>
      timezone == null ? '' : '?timezone=${Uri.encodeQueryComponent(timezone)}';

  AiProposal _p(ApiResponse res) => AiProposal.fromJson(res.data);

  /// Suggestions still waiting for a decision (any screen they came from).
  Future<List<AiProposal>> pendingActions() async {
    final res = await _client.sendJson('GET', '/api/v1/ai/actions');
    return [
      for (final p in res.raw as List<Object?>) AiProposal.fromJson(p! as Map<String, dynamic>),
    ];
  }

  Future<AiProposal> action(String id) async =>
      _p(await _client.sendJson('GET', '/api/v1/ai/actions/$id'));

  /// The user's edits; the result is a new revision that must be validated again.
  Future<AiProposal> editAction(
    String id,
    Map<String, Object?> payload, {
    String? timezone,
  }) async => _p(
    await _client.sendJson(
      'PATCH',
      '/api/v1/ai/actions/$id${_zone(timezone)}',
      body: {'payload': payload},
    ),
  );

  Future<AiProposal> validateAction(String id, {String? timezone}) async =>
      _p(await _client.sendJson('POST', '/api/v1/ai/actions/$id/validate${_zone(timezone)}'));

  /// Applies exactly [revision]; [idempotencyKey] makes a retried request safe.
  Future<AiProposal> confirm(
    String id, {
    required int revision,
    required String idempotencyKey,
    String? timezone,
  }) async => _p(
    await _client.sendJson(
      'POST',
      '/api/v1/ai/actions/$id/confirm${_zone(timezone)}',
      body: {'revision': revision, 'idempotency_key': idempotencyKey},
    ),
  );

  Future<List<AiBatchResult>> confirmBatch(
    List<AiProposal> proposals, {
    required String idempotencyKey,
    String? timezone,
  }) async {
    final res = await _client.sendJson(
      'POST',
      '/api/v1/ai/actions/batch/confirm${_zone(timezone)}',
      body: {
        'items': [
          for (final p in proposals) {'id': p.id, 'revision': p.revision},
        ],
        'idempotency_key': idempotencyKey,
      },
    );
    return [
      for (final r in res.data['results'] as List<Object?>)
        AiBatchResult.fromJson(r! as Map<String, dynamic>),
    ];
  }

  Future<AiProposal> reject(String id) async =>
      _p(await _client.sendJson('POST', '/api/v1/ai/actions/$id/reject'));

  Future<AiProposal> undo(String id) async =>
      _p(await _client.sendJson('POST', '/api/v1/ai/actions/$id/undo'));

  Future<List<AiMemory>> memories() async {
    final res = await _client.sendJson('GET', '/api/v1/ai/memories');
    return [
      for (final m in res.raw as List<Object?>) AiMemory.fromJson(m! as Map<String, dynamic>),
    ];
  }

  Future<AiMemory> updateMemory(String id, String content) async => AiMemory.fromJson(
    (await _client.sendJson('PATCH', '/api/v1/ai/memories/$id', body: {'content': content})).data,
  );

  Future<void> deleteMemory(String id) => _client.sendJson('DELETE', '/api/v1/ai/memories/$id');

  Future<void> clearMemories() => _client.sendJson('DELETE', '/api/v1/ai/memories');

  Future<AiUsage> usage() async =>
      AiUsage.fromJson((await _client.sendJson('GET', '/api/v1/ai/usage')).data);

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static List<AiProposal> _proposals(Object? list) => [
    for (final p in list as List<Object?>? ?? const [])
      AiProposal.fromJson(p! as Map<String, dynamic>),
  ];
}

final aiApiProvider = Provider<AiApi>((ref) => AiApi(ref.watch(authenticatedApiClientProvider)));
