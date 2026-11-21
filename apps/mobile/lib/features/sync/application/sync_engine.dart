import '../../../core/network/api_client.dart';
import '../../../core/sync/sync_store.dart';
import '../data/sync_api.dart';

enum SyncRunResult {
  /// Outbox empty and every page pulled: local and server state reconciled.
  synced,

  /// Some operations wait (retry scheduled) or need the user (conflicts).
  pending,

  /// Network/timeout: nothing lost, retried later.
  offline,

  /// Server error or rate limit: retried later.
  serverError,

  /// No valid session for the workspace's account.
  authRequired,

  /// The account or workspace changed during the run; nothing more was written.
  cancelled,
}

/// One synchronization run for one workspace and one account (docs/SYNC_ARCHITECTURE.md
/// §6). Pure: dependencies are injected so it is tested without Flutter or a network.
class SyncEngine {
  SyncEngine({
    required this.store,
    required this.api,
    required this.token,
    required this.isCurrent,
    this.pushBatch = 50,
    this.pullPage = 200,
  });

  final SyncStore store;
  final SyncApi api;

  /// Access token for the workspace's account (`refresh: true` renews it), or null.
  final Future<String?> Function({required bool refresh}) token;

  /// False once the account, session or workspace changed: stop without writing.
  final bool Function() isCurrent;
  final int pushBatch;
  final int pullPage;

  static const _maxPushRounds = 20;

  Future<SyncRunResult> run() async {
    var bearer = await token(refresh: false) ?? await token(refresh: true);
    if (bearer == null) return SyncRunResult.authRequired;
    if (!isCurrent()) return SyncRunResult.cancelled;
    var renewed = false; // at most one token renewal per run: never loop on 401

    Future<bool> renew() async {
      if (renewed) return false;
      renewed = true;
      bearer = await token(refresh: true);
      return bearer != null && isCurrent();
    }

    // ---- push -----------------------------------------------------------------------
    for (var round = 0; round < _maxPushRounds; round++) {
      final ops = await store.takeDue(pushBatch);
      if (ops.isEmpty) break;
      List<PushOutcome> outcomes;
      try {
        outcomes = await api.push(bearer!, ops);
      } on ApiException catch (e) {
        if (!isCurrent()) return SyncRunResult.cancelled;
        if (e.statusCode == 401) {
          if (await renew()) continue; // same operations, new token, same operation ids
          return isCurrent() ? SyncRunResult.authRequired : SyncRunResult.cancelled;
        }
        await store.deferAll(ops);
        return _failure(e);
      }
      if (!isCurrent()) return SyncRunResult.cancelled;
      await store.applyOutcomes(ops, outcomes);
    }

    // ---- pull -----------------------------------------------------------------------
    var cursor = await store.cursor();
    var fullResync = false;
    final seen = <String>{};
    while (true) {
      PulledPage page;
      try {
        page = await api.pull(bearer!, cursor, limit: pullPage);
      } on ApiException catch (e) {
        if (!isCurrent()) return SyncRunResult.cancelled;
        if (e.statusCode == 410 && !fullResync) {
          // Tombstones older than our cursor were purged: start over from 0.
          fullResync = true;
          cursor = 0;
          seen.clear();
          continue;
        }
        if (e.statusCode == 401) {
          if (await renew()) continue;
          return isCurrent() ? SyncRunResult.authRequired : SyncRunResult.cancelled;
        }
        return _failure(e);
      }
      if (!isCurrent()) return SyncRunResult.cancelled;
      // Page and cursor are committed together: a crash never advances past data.
      seen.addAll(await store.applyPage(page.changes, page.nextCursor));
      cursor = page.nextCursor;
      if (!page.hasMore) break;
    }
    if (fullResync) await store.sweep(seen);

    if (await store.hasDuePending() || await _needsAttention()) return SyncRunResult.pending;
    await store.markSynced();
    return SyncRunResult.synced;
  }

  Future<bool> _needsAttention() async {
    final counts = await store.counts();
    return counts.conflicts > 0 || counts.failed > 0;
  }

  static SyncRunResult _failure(ApiException e) => switch (e.kind) {
    ApiFailureKind.network || ApiFailureKind.timeout => SyncRunResult.offline,
    _ => SyncRunResult.serverError,
  };
}
