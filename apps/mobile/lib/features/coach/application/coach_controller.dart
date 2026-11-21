import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/ids.dart';
import '../../../core/time/clock.dart';
import '../domain/ai_coach_service.dart';

final aiCoachServiceProvider = Provider<AiCoachService>((ref) => const UnavailableAiCoachService());

enum CoachError { unavailable, failed }

class CoachState {
  const CoachState({this.messages = const [], this.sending = false, this.error});

  final List<CoachMessage> messages;
  final bool sending;
  final CoachError? error;

  CoachState copyWith({
    List<CoachMessage>? messages,
    bool? sending,
    CoachError? Function()? error,
  }) => CoachState(
    messages: messages ?? this.messages,
    sending: sending ?? this.sending,
    error: error != null ? error() : this.error,
  );
}

/// Conversation state. Messages stay in memory on the device only and are
/// discarded when the app closes. In Phase 02 nothing is sent anywhere.
class CoachController extends Notifier<CoachState> {
  @override
  CoachState build() => const CoachState();

  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || state.sending) return;
    final body = trimmed.length > CoachMessage.maxLength
        ? trimmed.substring(0, CoachMessage.maxLength)
        : trimmed;
    final message = CoachMessage(
      id: newUuid(),
      role: CoachRole.user,
      text: body,
      createdAt: ref.read(clockProvider)(),
    );
    state = state.copyWith(
      messages: [...state.messages, message],
      sending: true,
      error: () => null,
    );
    try {
      final reply = await ref.read(aiCoachServiceProvider).reply(state.messages);
      state = state.copyWith(messages: [...state.messages, reply], sending: false);
    } on AiCoachUnavailableException {
      state = state.copyWith(sending: false, error: () => CoachError.unavailable);
    } on Exception {
      state = state.copyWith(sending: false, error: () => CoachError.failed);
    }
  }

  void clear() => state = const CoachState();
}

final coachControllerProvider = NotifierProvider<CoachController, CoachState>(CoachController.new);
