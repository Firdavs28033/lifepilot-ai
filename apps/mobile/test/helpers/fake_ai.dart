import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/features/ai/ai.dart';
import 'package:lifepilot/features/ai/application/ai_controller.dart';

/// Server-shaped JSON (same keys as the backend's response schemas). Synthetic data only.
Map<String, dynamic> proposalJson(
  String id, {
  String type = 'create_task',
  String status = 'pending',
  String summary = 'Add a focus block',
  Map<String, dynamic>? payload,
}) => {
  'id': id,
  'action_type': type,
  'summary': summary,
  'payload':
      payload ??
      {
        'title': 'Focus block',
        'scheduled_date': '2026-11-21',
        'start_minute': 600,
        'end_minute': 660,
      },
  'status': status,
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
  'prompt_version': 'daily-1',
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

  static AiChatReply reply(
    String text, {
    String conversationId = 'c1',
    String id = 'm-reply',
    List<Map<String, dynamic>> proposals = const [],
    bool safety = false,
  }) => AiChatReply(
    conversationId: conversationId,
    message: AiChatMessage(id: id, fromUser: false, text: text, safety: safety),
    proposals: [for (final p in proposals) AiProposal.fromJson(p)],
  );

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
    return replies.removeAt(0)();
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
    return AiReview.fromJson(reviewResponse?.call(type) ?? reviewJson(type: type));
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
      proposals: [AiProposal.fromJson(proposalJson('p-plan'))],
      rejectedCount: 1,
    );
  }

  @override
  Future<AiPlan> decomposeGoal({required String goalId, required String language}) async {
    _call('decompose:$goalId');
    return AiPlan(
      summary: 'Three steps.',
      proposals: [
        AiProposal.fromJson(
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

  @override
  Future<AiProposal> confirm(String id, {String? timezone}) async {
    _call('confirm:$id');
    return AiProposal.fromJson(proposalJson(id, status: 'confirmed'));
  }

  @override
  Future<AiProposal> reject(String id) async {
    _call('reject:$id');
    return AiProposal.fromJson(proposalJson(id, status: 'rejected'));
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
