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

/// Confirms or rejects a proposal. A confirmed change was written through the server's sync
/// service, so the device pulls it right away.
class AiProposalActions {
  AiProposalActions(this._ref);

  final Ref _ref;

  Future<AiProposal> confirm(AiProposal proposal, {String? timezone}) async {
    final result = await _ref.read(aiApiProvider).confirm(proposal.id, timezone: timezone);
    if (result.status == 'confirmed') {
      unawaited(_ref.read(syncControllerProvider.notifier).syncNow(userInitiated: true));
    }
    return result;
  }

  Future<AiProposal> reject(AiProposal proposal) => _ref.read(aiApiProvider).reject(proposal.id);
}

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
