import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai/ai.dart';

/// Provider-independent AI coach contract. The app never calls a model provider: the only
/// implementation sends messages to the LifePilot backend, which enforces consent, scoping,
/// limits and safety (docs/AI_ENGINE_ARCHITECTURE.md).
abstract interface class AiCoachService {
  Future<AiChatReply> send({
    required String message,
    required String language,
    String? conversationId,
    String? timezone,
  });

  Future<List<AiConversation>> conversations();

  Future<List<AiChatMessage>> messages(String conversationId);

  Future<void> deleteConversation(String conversationId);
}

class RemoteAiCoachService implements AiCoachService {
  RemoteAiCoachService(this._api);

  final AiApi _api;

  @override
  Future<AiChatReply> send({
    required String message,
    required String language,
    String? conversationId,
    String? timezone,
  }) => _api.chat(
    message: message,
    language: language,
    conversationId: conversationId,
    timezone: timezone,
  );

  @override
  Future<List<AiConversation>> conversations() => _api.conversations();

  @override
  Future<List<AiChatMessage>> messages(String conversationId) => _api.messages(conversationId);

  @override
  Future<void> deleteConversation(String conversationId) => _api.deleteConversation(conversationId);
}

final aiCoachServiceProvider = Provider<AiCoachService>(
  (ref) => RemoteAiCoachService(ref.watch(aiApiProvider)),
);
