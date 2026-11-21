import 'package:flutter/foundation.dart';

enum CoachRole { user, assistant }

@immutable
class CoachMessage {
  const CoachMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
  });

  static const maxLength = 2000;

  final String id;
  final CoachRole role;
  final String text;
  final DateTime createdAt;
}

/// Thrown when no AI backend is available (always, in Phase 02).
class AiCoachUnavailableException implements Exception {
  const AiCoachUnavailableException();
}

/// Provider-independent AI coach contract.
///
/// A future implementation will call the backend's AI gateway (never a vendor
/// SDK from the app), only after explicit user consent and under a documented
/// processing policy (see docs/AI_ARCHITECTURE.md).
abstract interface class AiCoachService {
  /// Whether the coach can answer at all. Drives the UI's availability notice.
  bool get isAvailable;

  /// Returns the assistant's reply to the conversation [history].
  ///
  /// Throws [AiCoachUnavailableException] when the coach is unavailable.
  Future<CoachMessage> reply(List<CoachMessage> history);
}

/// The only Phase 02 binding: no network, no model, no simulated answers.
class UnavailableAiCoachService implements AiCoachService {
  const UnavailableAiCoachService();

  @override
  bool get isAvailable => false;

  @override
  Future<CoachMessage> reply(List<CoachMessage> history) =>
      Future.error(const AiCoachUnavailableException());
}
