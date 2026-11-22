import 'package:flutter/foundation.dart';

/// Must match the backend's CONSENT_VERSION (docs/AI_PRIVACY.md).
const aiConsentVersion = '2026-11-ai-1';

/// Data categories the user can share with the AI (docs/AI_PRIVACY.md §2).
enum AiCategory { tasks, goals, habits, preferences, conversationHistory, memory }

extension AiCategoryWire on AiCategory {
  String get wire => switch (this) {
    AiCategory.conversationHistory => 'conversation_history',
    _ => name,
  };

  static AiCategory? parse(String value) {
    for (final c in AiCategory.values) {
      if (c.wire == value) return c;
    }
    return null;
  }
}

@immutable
class AiStatus {
  const AiStatus({required this.configured, required this.consentGiven, required this.enabled});

  factory AiStatus.fromJson(Map<String, dynamic> j) => AiStatus(
    configured: j['configured'] == true,
    consentGiven: j['consent_given'] == true,
    enabled: j['ai_enabled'] == true,
  );

  /// The server has a working AI provider.
  final bool configured;
  final bool consentGiven;
  final bool enabled;

  bool get ready => configured && consentGiven && enabled;
}

@immutable
class AiPreferences {
  const AiPreferences({
    required this.enabled,
    required this.memoryEnabled,
    required this.categories,
    required this.coachingStyle,
    this.consentVersion,
  });

  factory AiPreferences.fromJson(Map<String, dynamic> j) => AiPreferences(
    enabled: j['ai_enabled'] == true,
    memoryEnabled: j['memory_enabled'] == true,
    categories: {
      for (final c in (j['permitted_categories'] as List<Object?>? ?? const []))
        ?AiCategoryWire.parse(c.toString()),
    },
    coachingStyle: j['coaching_style'] as String? ?? 'balanced',
    consentVersion: j['consent_version'] as String?,
  );

  final bool enabled;
  final bool memoryEnabled;
  final Set<AiCategory> categories;
  final String coachingStyle;
  final String? consentVersion;
}

@immutable
class AiProposal {
  const AiProposal({
    required this.id,
    required this.actionType,
    required this.summary,
    required this.payload,
    required this.status,
    this.result,
  });

  factory AiProposal.fromJson(Map<String, dynamic> j) => AiProposal(
    id: j['id'] as String,
    actionType: j['action_type'] as String,
    summary: j['summary'] as String,
    payload: Map<String, dynamic>.from(j['payload'] as Map),
    status: j['status'] as String,
    result: j['result'] == null ? null : Map<String, dynamic>.from(j['result'] as Map),
  );

  final String id;
  final String actionType;
  final String summary;
  final Map<String, dynamic> payload;

  /// pending · confirmed · rejected · expired · failed
  final String status;
  final Map<String, dynamic>? result;

  AiProposal withStatus(String status, [Map<String, dynamic>? result]) => AiProposal(
    id: id,
    actionType: actionType,
    summary: summary,
    payload: payload,
    status: status,
    result: result ?? this.result,
  );
}

@immutable
class AiChatMessage {
  const AiChatMessage({
    required this.id,
    required this.fromUser,
    required this.text,
    this.safety = false,
  });

  factory AiChatMessage.fromJson(Map<String, dynamic> j) => AiChatMessage(
    id: j['id'] as String,
    fromUser: j['role'] == 'user',
    text: j['content'] as String,
    safety: j['status'] == 'safety',
  );

  final String id;
  final bool fromUser;
  final String text;

  /// A fixed safety response (crisis support), not model output.
  final bool safety;
}

@immutable
class AiConversation {
  const AiConversation({required this.id, required this.title, required this.updatedAt});

  factory AiConversation.fromJson(Map<String, dynamic> j) => AiConversation(
    id: j['id'] as String,
    title: j['title'] as String,
    updatedAt: DateTime.parse(j['updated_at'] as String).toLocal(),
  );

  final String id;
  final String title;
  final DateTime updatedAt;
}

@immutable
class AiChatReply {
  const AiChatReply({required this.conversationId, required this.message, required this.proposals});

  final String conversationId;
  final AiChatMessage message;
  final List<AiProposal> proposals;
}

@immutable
class AiReview {
  const AiReview({
    required this.id,
    required this.type,
    required this.periodStart,
    required this.periodEnd,
    required this.generated,
    required this.snapshot,
    required this.content,
    required this.proposals,
    this.reflection,
  });

  factory AiReview.fromJson(Map<String, dynamic> j) => AiReview(
    id: j['id'] as String,
    type: j['review_type'] as String,
    periodStart: DateTime.parse(j['period_start'] as String),
    periodEnd: DateTime.parse(j['period_end'] as String),
    generated: j['generation_status'] == 'generated',
    snapshot: Map<String, dynamic>.from(j['analytics_snapshot'] as Map),
    content: j['content'] == null ? null : Map<String, dynamic>.from(j['content'] as Map),
    proposals: [
      for (final p in (j['proposals'] as List<Object?>? ?? const []))
        AiProposal.fromJson(p! as Map<String, dynamic>),
    ],
    reflection: j['reflection'] as String?,
  );

  final String id;

  /// morning · midday · daily · weekly · monthly
  final String type;
  final DateTime periodStart;
  final DateTime periodEnd;

  /// True when written by the AI; false = facts only ("generated without AI").
  final bool generated;
  final Map<String, dynamic> snapshot;
  final Map<String, dynamic>? content;
  final List<AiProposal> proposals;
  final String? reflection;

  String? get summary => content?['summary'] as String?;

  List<String> section(String key) => [
    for (final v in (content?[key] as List<Object?>? ?? const [])) v.toString(),
  ];
}

@immutable
class AiMemory {
  const AiMemory({
    required this.id,
    required this.type,
    required this.content,
    required this.source,
  });

  factory AiMemory.fromJson(Map<String, dynamic> j) => AiMemory(
    id: j['id'] as String,
    type: j['memory_type'] as String,
    content: j['content'] as String,
    source: j['source'] as String,
  );

  final String id;
  final String type;
  final String content;
  final String source;
}

@immutable
class AiUsage {
  const AiUsage({
    required this.today,
    required this.month,
    required this.dailyLimit,
    required this.monthlyLimit,
  });

  factory AiUsage.fromJson(Map<String, dynamic> j) => AiUsage(
    today: j['requests_today'] as int,
    month: j['requests_this_month'] as int,
    dailyLimit: j['daily_limit'] as int,
    monthlyLimit: j['monthly_limit'] as int,
  );

  final int today;
  final int month;
  final int dailyLimit;
  final int monthlyLimit;
}

@immutable
class AiPlan {
  const AiPlan({required this.summary, required this.proposals, required this.rejectedCount});

  final String summary;
  final List<AiProposal> proposals;
  final int rejectedCount;
}
