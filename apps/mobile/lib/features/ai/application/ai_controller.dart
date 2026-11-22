import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../account/account.dart';
import '../../sync/sync.dart';
import '../data/ai_api.dart';
import '../domain/ai_models.dart';

enum AiAvailability {
  /// Not signed in: AI needs an account (guest data never goes to AI).
  signedOut,
  loading,

  /// The server has no AI provider configured.
  notConfigured,

  /// Signed in, AI configured, but the user has not opted in.
  needsConsent,
  ready,

  /// The server could not be reached; AI is unavailable, everything else works.
  offline,
}

@immutable
class AiAccess {
  const AiAccess(this.availability, {this.preferences});

  final AiAvailability availability;
  final AiPreferences? preferences;

  bool get ready => availability == AiAvailability.ready;
}

/// Whether AI can be used right now, and the user's AI preferences.
class AiAccessController extends Notifier<AiAccess> {
  int _generation = 0;

  @override
  AiAccess build() {
    // Listened (not watched): the switch to another account takes effect at once, so an
    // answer for the previous account is never applied.
    ref.listen(accountControllerProvider.select((s) => s.user?.id), (_, userId) {
      state = _start(userId);
    });
    return _start(ref.read(accountControllerProvider).user?.id);
  }

  AiAccess _start(String? userId) {
    _generation++;
    if (userId == null) return const AiAccess(AiAvailability.signedOut);
    Future.microtask(refresh);
    return const AiAccess(AiAvailability.loading);
  }

  AiApi get _api => ref.read(aiApiProvider);

  Future<void> refresh() async {
    final generation = _generation;
    bool stale() => generation != _generation;
    try {
      final status = await _api.status();
      if (stale()) return;
      if (!status.configured) {
        state = const AiAccess(AiAvailability.notConfigured);
        return;
      }
      final prefs = await _api.preferences();
      if (stale()) return;
      state = AiAccess(
        status.ready ? AiAvailability.ready : AiAvailability.needsConsent,
        preferences: prefs,
      );
    } on ApiException catch (e) {
      if (stale()) return;
      state = AiAccess(
        e.kind == ApiFailureKind.network || e.kind == ApiFailureKind.timeout
            ? AiAvailability.offline
            : AiAvailability.notConfigured,
      );
    }
  }

  /// Opt in with the chosen categories (the consent screen's "Turn on").
  Future<void> acceptConsent({required Set<AiCategory> categories, required bool memory}) async {
    final prefs = await _api.updatePreferences({
      'ai_enabled': true,
      'memory_enabled': memory,
      'permitted_categories': [for (final c in categories) c.wire],
      'accept_consent_version': aiConsentVersion,
    });
    state = AiAccess(AiAvailability.ready, preferences: prefs);
  }

  Future<void> update(Map<String, Object?> changes) async {
    final prefs = await _api.updatePreferences(changes);
    state = AiAccess(
      prefs.enabled && prefs.consentVersion == aiConsentVersion
          ? AiAvailability.ready
          : AiAvailability.needsConsent,
      preferences: prefs,
    );
  }
}

final aiAccessProvider = NotifierProvider<AiAccessController, AiAccess>(AiAccessController.new);

/// The device's zone as an IANA name the server understands ("today" and "now" for checks).
/// Floating local dates mean the UTC offset is enough; half-hour zones fall back to UTC dates.
String? aiTimezone() {
  final offset = DateTime.now().timeZoneOffset;
  if (offset.inMinutes % 60 != 0) return null;
  final hours = offset.inHours;
  // IANA "Etc/GMT" zones have inverted signs.
  return hours == 0 ? 'UTC' : 'Etc/GMT${hours > 0 ? '-' : '+'}${hours.abs()}';
}

/// The suggestion workflow (docs/AI_ACTION_PROTOCOL.md). Every step is a separate,
/// authenticated request made because the user tapped something; the server checks the
/// suggestion again right before executing it, and executed changes arrive through sync.
class AiProposalActions {
  AiProposalActions(this._ref);

  final Ref _ref;

  AiApi get _api => _ref.read(aiApiProvider);

  void _sync() =>
      unawaited(_ref.read(syncControllerProvider.notifier).syncNow(userInitiated: true));

  /// Checks a suggestion that is not ready (edited, conflicting, or saved while offline).
  Future<AiProposal> validate(AiProposal p) => _api.validateAction(p.id, timezone: aiTimezone());

  /// Applies the revision the user is looking at. [idempotencyKey] must stay the same when the
  /// same tap is retried, so a lost response can never apply the change twice.
  Future<AiProposal> apply(AiProposal p, {required String idempotencyKey}) async {
    var current = p;
    if (!current.ready) {
      current = await validate(current);
      if (!current.ready) return current; // conflict: the user decides what to change
    }
    final result = await _api.confirm(
      current.id,
      revision: current.revision,
      idempotencyKey: idempotencyKey,
      timezone: aiTimezone(),
    );
    if (result.executed) _sync();
    return result;
  }

  /// Saves the user's changes as a new revision and checks it.
  Future<AiProposal> edit(AiProposal p, Map<String, Object?> changes) async {
    final edited = await _api.editAction(p.id, changes, timezone: aiTimezone());
    return validate(edited);
  }

  /// Applies several suggestions; each one succeeds or fails on its own.
  Future<List<AiBatchResult>> applyAll(
    List<AiProposal> proposals, {
    required String idempotencyKey,
  }) async {
    final ready = <AiProposal>[];
    for (final p in proposals) {
      ready.add(p.ready ? p : await validate(p));
    }
    final results = await _api.confirmBatch(
      ready,
      idempotencyKey: idempotencyKey,
      timezone: aiTimezone(),
    );
    if (results.any((r) => r.ok)) _sync();
    return results;
  }

  Future<AiProposal> reject(AiProposal p) => _api.reject(p.id);

  Future<AiProposal> undo(AiProposal p) async {
    final result = await _api.undo(p.id);
    _sync();
    return result;
  }
}

/// Suggestions waiting for a decision, for the current account (re-fetched after a switch).
final aiPendingActionsProvider = FutureProvider.autoDispose<List<AiProposal>>((ref) {
  ref.watch(accountControllerProvider.select((s) => s.user?.id));
  if (!ref.watch(aiAccessProvider.select((a) => a.ready))) return const [];
  return ref.watch(aiApiProvider).pendingActions();
});

final aiProposalActionsProvider = Provider<AiProposalActions>(AiProposalActions.new);

/// User-facing kind of an AI failure (error codes from docs/AI_COST_CONTROL.md).
enum AiErrorKind { offline, unavailable, consent, quota, busy, failed }

AiErrorKind aiErrorKind(Object error) {
  if (error is! ApiException) return AiErrorKind.failed;
  if (error.kind == ApiFailureKind.network || error.kind == ApiFailureKind.timeout) {
    return AiErrorKind.offline;
  }
  return switch (error.code) {
    'ai_consent_required' || 'ai_category_required' => AiErrorKind.consent,
    'ai_unavailable' || 'ai_budget_exhausted' => AiErrorKind.unavailable,
    'ai_quota_exceeded' || 'rate_limited' => AiErrorKind.quota,
    'ai_busy' => AiErrorKind.busy,
    _ => AiErrorKind.failed,
  };
}
