import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/account.dart';
import '../../ai/ai.dart';
import '../domain/ai_coach_service.dart';

const coachMaxLength = 4000;

@immutable
class CoachState {
  const CoachState({
    this.conversationId,
    this.messages = const [],
    this.proposals = const {},
    this.sending = false,
    this.error,
    this.unsent,
  });

  final String? conversationId;
  final List<AiChatMessage> messages;

  /// Proposals attached to an assistant message id.
  final Map<String, List<AiProposal>> proposals;
  final bool sending;
  final AiErrorKind? error;

  /// The last message that failed to send, kept so it can be retried (never sent on its own).
  final String? unsent;

  CoachState copyWith({
    String? Function()? conversationId,
    List<AiChatMessage>? messages,
    Map<String, List<AiProposal>>? proposals,
    bool? sending,
    AiErrorKind? Function()? error,
    String? Function()? unsent,
  }) => CoachState(
    conversationId: conversationId != null ? conversationId() : this.conversationId,
    messages: messages ?? this.messages,
    proposals: proposals ?? this.proposals,
    sending: sending ?? this.sending,
    error: error != null ? error() : this.error,
    unsent: unsent != null ? unsent() : this.unsent,
  );
}

/// One conversation with the coach. Bound to the signed-in account: switching accounts or
/// signing out discards it, and a reply that arrives afterwards is ignored.
class CoachController extends Notifier<CoachState> {
  int _generation = 0;

  @override
  CoachState build() {
    // Listened (not watched) so the reset happens the moment the account changes, before
    // any late reply can be written into the next account's view.
    ref.listen(accountControllerProvider.select((s) => s.user?.id), (_, _) {
      _generation++;
      state = const CoachState();
    });
    return const CoachState();
  }

  AiCoachService get _service => ref.read(aiCoachServiceProvider);

  Future<void> send(String text, {required String language, String? timezone}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || state.sending) return;
    final body = trimmed.length > coachMaxLength ? trimmed.substring(0, coachMaxLength) : trimmed;
    final generation = ++_generation;
    final pending = AiChatMessage(id: 'pending-$generation', fromUser: true, text: body);
    state = state.copyWith(
      messages: [...state.messages, pending],
      sending: true,
      error: () => null,
      unsent: () => null,
    );
    try {
      final reply = await _service.send(
        message: body,
        language: language,
        conversationId: state.conversationId,
        timezone: timezone,
      );
      if (generation != _generation) return; // stopped, or the account changed
      state = state.copyWith(
        conversationId: () => reply.conversationId,
        messages: [...state.messages, reply.message],
        proposals: {...state.proposals, reply.message.id: reply.proposals},
        sending: false,
      );
    } on Object catch (error) {
      if (generation != _generation) return;
      state = state.copyWith(
        messages: [
          for (final m in state.messages)
            if (m.id != pending.id) m,
        ],
        sending: false,
        error: () => aiErrorKind(error),
        unsent: () => body,
      );
    }
  }

  /// Stops waiting for the current reply. The server may still finish it; it will appear in
  /// the conversation history, never in another account's view.
  void stop() {
    if (!state.sending) return;
    _generation++;
    final last = state.messages.isEmpty ? null : state.messages.last;
    state = state.copyWith(
      messages: [
        for (final m in state.messages)
          if (m != last || !m.id.startsWith('pending-')) m,
      ],
      sending: false,
      unsent: () => last?.text,
    );
  }

  void updateProposal(String messageId, AiProposal updated) {
    final list = state.proposals[messageId] ?? const [];
    state = state.copyWith(
      proposals: {
        ...state.proposals,
        messageId: [for (final p in list) p.id == updated.id ? updated : p],
      },
    );
  }

  void newConversation() {
    _generation++;
    state = const CoachState();
  }

  Future<void> open(String conversationId) async {
    final generation = ++_generation;
    final messages = await _service.messages(conversationId);
    if (generation != _generation) return;
    state = CoachState(conversationId: conversationId, messages: messages);
  }
}

final coachControllerProvider = NotifierProvider<CoachController, CoachState>(CoachController.new);
