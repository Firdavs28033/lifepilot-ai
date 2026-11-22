import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/features/ai/ai.dart';
import 'package:lifepilot/features/ai/application/ai_controller.dart';

/// Server-shaped JSON (same keys as the backend's response schemas). Synthetic data only.
Map<String, dynamic> proposalJson(
  String id, {
  String type = 'create_task',
  String status = 'validated',
  String summary = 'Add a focus block',
  Map<String, dynamic>? payload,
  Map<String, dynamic>? validation,
  String? explanation,
  List<String> evidence = const [],
}) => {
  'id': id,
  'action_type': type,
  'summary': summary,
  'explanation': explanation,
  'evidence': evidence,
  'payload':
      payload ??
      {
        'title': 'Focus block',
        'scheduled_date': '2026-11-21',
        'start_minute': 600,
        'end_minute': 660,
        'priority': 'medium',
      },
  'original_payload': null,
  'status': status,
  'revision': 1,
  'validated_revision': status == 'validated' ? 1 : null,
  'validation':
      validation ?? {'ok': status == 'validated', 'issues': <Object>[], 'alternatives': <Object>[]},
  'edited': false,
  'can_undo': false,
  'undone_at': null,
  'created_at': '2026-11-21T09:00:00Z',
  'expires_at': '2026-11-22T09:00:00Z',
  'result': null,
};

Map<String, dynamic> preferencesJson({
  bool enabled = true,
  bool memory = false,
  List<String> categories = const ['tasks', 'goals', 'habits', 'preferences'],
  String style = 'balanced',
  String? consentVersion = aiConsentVersion,
}) => {
  'ai_enabled': enabled,
  'memory_enabled': memory,
  'permitted_categories': categories,
  'coaching_style': style,
  'preferred_language': null,
  'review_times': <String, String>{},
  'consent_version': consentVersion,
  'consented_at': consentVersion == null ? null : '2026-11-21T09:00:00Z',
  'current_consent_version': aiConsentVersion,
};

Map<String, dynamic> reviewJson({
  String id = 'r1',
  String type = 'daily',
  bool generated = true,
  List<Map<String, dynamic>> proposals = const [],
}) => {
  'id': id,
  'review_type': type,
  'period_start': '2026-11-21',
  'period_end': '2026-11-21',
  'language': 'en',
  'generation_status': generated ? 'generated' : 'deterministic_only',
  'analytics_snapshot': {
    'tasks': {
      'planned': 3,
      'completed': 2,
      'high_priority_planned': 1,
      'high_priority_completed': 1,
    },
    'habits': {'scheduled': 2, 'done': 1, 'missed': 0, 'unrecorded': 1},
    'goals': {'active': 1, 'milestones_completed_in_period': 0},
  },
  'content': generated
      ? {
          'summary': 'A steady day: two of three tasks done.',
          'completed': ['Write report'],
          'priorities': ['Call the bank before noon'],
          'reflection_questions': ['What made the morning work?'],
        }
      : null,
  'prompt_version': 'daily-2',
  'reflection': null,
  'created_at': '2026-11-21T20:00:00Z',
  'proposals': proposals,
};

/// Scriptable [AiApi]: records each call; responses are set per test. Never reaches a network
/// or an AI provider, and never invents replies: a test must queue every reply it expects.
class FakeAiApi implements AiApi {
  final calls = <String>[];
  final chatRequests = <Map<String, Object?>>[];
  final preferenceUpdates = <Map<String, Object?>>[];

  Map<String, dynamic> prefs = preferencesJson();
  final replies = <FutureOr<AiChatReply> Function()>[];
  List<AiMemory> memoryList = [];
  List<AiReview> reviewList = [];
  final generatedReviews = <String>[];
  Map<String, dynamic> Function(String type)? reviewResponse;
  Object? error;

  void _call(String name) {
    calls.add(name);
    final e = error;
    if (e != null) throw e;
  }

  static final _issued = <String, Map<String, dynamic>>{};

  static AiChatReply reply(
    String text, {
    String conversationId = 'c1',
    String id = 'm-reply',
    List<Map<String, dynamic>> proposals = const [],
    bool safety = false,
  }) {
    for (final p in proposals) {
      _issued[p['id'] as String] = p;
    }
    return AiChatReply(
      conversationId: conversationId,
      message: AiChatMessage(id: id, fromUser: false, text: text, safety: safety),
      proposals: [for (final p in proposals) AiProposal.fromJson(p)],
    );
  }

  @override
  Future<AiStatus> status() async {
    _call('status');
    return AiStatus.fromJson({
      'configured': true,
      'consent_version': aiConsentVersion,
      'consent_given': prefs['consent_version'] == aiConsentVersion,
      'ai_enabled': prefs['ai_enabled'],
    });
  }

  @override
  Future<AiPreferences> preferences() async {
    _call('preferences');
    return AiPreferences.fromJson(prefs);
  }

  @override
  Future<AiPreferences> updatePreferences(Map<String, Object?> changes) async {
    _call('updatePreferences');
    preferenceUpdates.add(changes);
    prefs = {...prefs, ...changes};
    if (changes['accept_consent_version'] != null) {
      prefs['consent_version'] = changes['accept_consent_version'];
    }
    return AiPreferences.fromJson(prefs);
  }

  @override
  Future<AiChatReply> chat({
    required String message,
    required String language,
    String? conversationId,
    String? timezone,
  }) async {
    _call('chat');
    chatRequests.add({'message': message, 'language': language, 'conversation_id': conversationId});
    if (replies.isEmpty) throw const ApiException(ApiFailureKind.server, code: 'ai_unavailable');
    final r = await replies.removeAt(0)();
    for (final p in r.proposals) {
      if (_issued[p.id] != null) actions[p.id] ??= {..._issued[p.id]!};
    }
    return r;
  }

  @override
  Future<List<AiConversation>> conversations() async {
    _call('conversations');
    return [
      AiConversation(id: 'c-old', title: 'Planning my week', updatedAt: DateTime(2026, 11, 20)),
    ];
  }

  @override
  Future<List<AiChatMessage>> messages(String conversationId) async {
    _call('messages:$conversationId');
    return const [
      AiChatMessage(id: 'o1', fromUser: true, text: 'Help me plan my week.'),
      AiChatMessage(id: 'o2', fromUser: false, text: 'Earlier answer'),
    ];
  }

  @override
  Future<void> deleteConversation(String id) async => _call('deleteConversation:$id');

  @override
  Future<AiReview> generateReview({
    required String type,
    required String language,
    String? timezone,
    bool force = false,
  }) async {
    _call('generateReview:$type${force ? ':force' : ''}');
    generatedReviews.add(type);
    final json = reviewResponse?.call(type) ?? reviewJson(type: type);
    for (final p in (json['proposals'] as List).cast<Map<String, dynamic>>()) {
      register(p);
    }
    return AiReview.fromJson(json);
  }

  @override
  Future<List<AiReview>> reviews() async {
    _call('reviews');
    return reviewList;
  }

  @override
  Future<AiPlan> plan({
    required DateTime day,
    required int availableFrom,
    required int availableTo,
    required String language,
  }) async {
    _call('plan:$availableFrom-$availableTo');
    return AiPlan(
      summary: 'A calm plan.',
      proposals: [register(proposalJson('p-plan'))],
      rejectedCount: 1,
    );
  }

  @override
  Future<AiPlan> decomposeGoal({required String goalId, required String language}) async {
    _call('decompose:$goalId');
    return AiPlan(
      summary: 'Three steps.',
      proposals: [
        register(
          proposalJson(
            'p-goal',
            type: 'create_milestone',
            summary: 'First milestone',
            payload: {'title': 'Draft outline'},
          ),
        ),
      ],
      rejectedCount: 0,
    );
  }

  // ---- action engine: a small stateful stand-in for /ai/actions ----

  /// Server-side proposals by id (registered as the fake hands them out).
  final actions = <String, Map<String, dynamic>>{};

  /// Ids whose next validation finds this conflict.
  final conflicts = <String, Map<String, dynamic>>{};

  /// Ids that fail inside a batch (reported, never applied).
  final failInBatch = <String>{};
  bool undoConflict = false;
  final confirmKeys = <String>[];

  AiProposal register(Map<String, dynamic> json) {
    actions[json['id'] as String] = {...json};
    return AiProposal.fromJson(json);
  }

  AiProposal _p(String id) => AiProposal.fromJson(actions[id]!);

  @override
  Future<List<AiProposal>> pendingActions() async {
    _call('pendingActions');
    return [
      for (final a in actions.values)
        if (const {'proposed', 'validated', 'previewed', 'conflict'}.contains(a['status']))
          AiProposal.fromJson(a),
    ];
  }

  @override
  Future<AiProposal> action(String id) async {
    _call('action:$id');
    return _p(id);
  }

  @override
  Future<AiProposal> editAction(String id, Map<String, Object?> payload, {String? timezone}) async {
    _call('edit:$id');
    final a = actions[id]!;
    a['original_payload'] ??= a['payload'];
    a['payload'] = {...a['payload'] as Map, ...payload};
    a['revision'] = (a['revision'] as int) + 1;
    a['validated_revision'] = null;
    a['status'] = 'proposed';
    a['edited'] = true;
    return _p(id);
  }

  @override
  Future<AiProposal> validateAction(String id, {String? timezone}) async {
    _call('validate:$id');
    final a = actions[id]!;
    final conflict = conflicts.remove(id);
    a['validation'] = conflict ?? {'ok': true, 'issues': <Object>[], 'alternatives': <Object>[]};
    a['status'] = conflict == null ? 'validated' : 'conflict';
    a['validated_revision'] = conflict == null ? a['revision'] : null;
    return _p(id);
  }

  Map<String, dynamic> _execute(String id, int revision, String key) {
    final a = actions[id]!;
    if (a['status'] == 'executed') return a;
    if (a['validated_revision'] != revision || a['revision'] != revision) {
      throw const ApiException(
        ApiFailureKind.client,
        statusCode: 409,
        code: 'proposal_revision_mismatch',
      );
    }
    a['status'] = 'executed';
    a['can_undo'] = true;
    a['result'] = {
      'entities': [
        {'entity_type': 'task', 'entity_id': 'task-$id', 'version': 1},
      ],
    };
    return a;
  }

  @override
  Future<AiProposal> confirm(
    String id, {
    required int revision,
    required String idempotencyKey,
    String? timezone,
  }) async {
    confirmKeys.add(idempotencyKey); // every attempt, so retries can be checked
    _call('confirm:$id');
    return AiProposal.fromJson(_execute(id, revision, idempotencyKey));
  }

  @override
  Future<List<AiBatchResult>> confirmBatch(
    List<AiProposal> proposals, {
    required String idempotencyKey,
    String? timezone,
  }) async {
    _call('batch:${proposals.map((p) => p.id).join(',')}');
    return [
      for (final p in proposals)
        if (failInBatch.contains(p.id))
          AiBatchResult(
            id: p.id,
            ok: false,
            error: 'conflict',
            proposal: AiProposal.fromJson(
              (actions[p.id]!..['status'] = 'conflict')..['validated_revision'] = null,
            ),
          )
        else
          AiBatchResult(
            id: p.id,
            ok: true,
            proposal: AiProposal.fromJson(_execute(p.id, p.revision, '$idempotencyKey-${p.id}')),
          ),
    ];
  }

  @override
  Future<AiProposal> reject(String id) async {
    _call('reject:$id');
    actions[id]!['status'] = 'rejected';
    return _p(id);
  }

  @override
  Future<AiProposal> undo(String id) async {
    _call('undo:$id');
    if (undoConflict) {
      throw const ApiException(ApiFailureKind.client, statusCode: 409, code: 'undo_conflict');
    }
    actions[id]!
      ..['undone_at'] = '2026-11-21T10:00:00Z'
      ..['can_undo'] = false;
    return _p(id);
  }

  @override
  Future<List<AiMemory>> memories() async {
    _call('memories');
    return memoryList;
  }

  @override
  Future<AiMemory> updateMemory(String id, String content) async {
    _call('updateMemory:$id:$content');
    final m = AiMemory.fromJson({
      'id': id,
      'memory_type': 'preference',
      'content': content,
      'source': 'user',
    });
    memoryList = [for (final x in memoryList) x.id == id ? m : x];
    return m;
  }

  @override
  Future<void> deleteMemory(String id) async {
    _call('deleteMemory:$id');
    memoryList = [
      for (final x in memoryList)
        if (x.id != id) x,
    ];
  }

  @override
  Future<void> clearMemories() async {
    _call('clearMemories');
    memoryList = [];
  }

  @override
  Future<AiUsage> usage() async {
    _call('usage');
    return AiUsage.fromJson({
      'requests_today': 3,
      'requests_this_month': 12,
      'daily_limit': 40,
      'monthly_limit': 600,
      'input_tokens_this_month': 0,
      'output_tokens_this_month': 0,
    });
  }
}

/// Fixed AI availability for screen tests (the real controller asks the server).
class FixedAiAccess extends AiAccessController {
  FixedAiAccess(this.initial);

  final AiAccess initial;

  @override
  AiAccess build() => initial;
}

List<Override> aiOverrides(FakeAiApi api, AiAvailability availability) => [
  aiApiProvider.overrideWithValue(api),
  aiAccessProvider.overrideWith(
    () => FixedAiAccess(
      AiAccess(
        availability,
        preferences: availability == AiAvailability.ready
            ? AiPreferences.fromJson(api.prefs)
            : null,
      ),
    ),
  ),
];
