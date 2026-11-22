import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_environment.dart';
import '../../../core/data/app_database.dart';
import '../../../core/data/workspace.dart';
import '../../../core/network/api_client.dart';
import '../../../core/sync/sync_store.dart';
import '../../../core/time/clock.dart';
import '../../account/account.dart';
import '../data/sync_api.dart';
import 'sync_engine.dart';

/// What the user sees (docs/SYNC_ARCHITECTURE.md §6, never "synced" before reconciliation).
enum SyncState { localOnly, synced, syncing, pending, offline, failed, attention }

@immutable
class SyncStatus {
  const SyncStatus({
    this.active = false,
    this.running = false,
    this.lastResult,
    this.counts = const SyncCounts(),
    this.lastSyncedAt,
  });

  /// Signed in, workspace owned by this account, no pending workspace choice.
  final bool active;
  final bool running;
  final SyncRunResult? lastResult;
  final SyncCounts counts;
  final DateTime? lastSyncedAt;

  SyncState get state {
    if (!active) return SyncState.localOnly;
    if (running) return SyncState.syncing;
    if (counts.conflicts > 0 || counts.failed > 0) return SyncState.attention;
    return switch (lastResult) {
      SyncRunResult.offline => SyncState.offline,
      SyncRunResult.serverError || SyncRunResult.authRequired => SyncState.failed,
      SyncRunResult.synced when counts.pending == 0 => SyncState.synced,
      _ => SyncState.pending,
    };
  }

  SyncStatus copyWith({
    bool? running,
    SyncRunResult? lastResult,
    SyncCounts? counts,
    DateTime? lastSyncedAt,
  }) => SyncStatus(
    active: active,
    running: running ?? this.running,
    lastResult: lastResult ?? this.lastResult,
    counts: counts ?? this.counts,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
  );
}

/// Sync HTTP client (no auth interceptor: the engine passes a token bound to one account).
final syncApiProvider = Provider<SyncApi>((ref) {
  final client = ApiClient.fromEnvironment(ref.watch(appEnvironmentProvider));
  ref.onDispose(client.close);
  return SyncApi(client);
});

/// Coordinates sync for the open workspace. Rebuilt (and previous runs invalidated)
/// whenever the account or the workspace changes.
class SyncController extends Notifier<SyncStatus> {
  static const debounce = Duration(seconds: 2);

  int _generation = 0;
  Future<void>? _running;
  bool _rerun = false;
  Timer? _debounce;
  Timer? _retry;
  int _failures = 0;

  @override
  SyncStatus build() {
    final db = ref.watch(appDatabaseProvider);
    final account = ref.watch(
      accountControllerProvider.select(
        (s) => (userId: s.user?.id, choicePending: s.workspaceChoicePending),
      ),
    );
    final generation = ++_generation;
    _running = null;
    _rerun = false;
    ref.onDispose(() {
      _debounce?.cancel();
      _retry?.cancel();
    });

    final userId = account.userId;
    final registry = ref.read(workspaceRegistryProvider);
    final switcher = ref.read(workspaceSwitcherProvider);
    final owned =
        userId != null &&
        !account.choicePending &&
        registry.accountFile(userId) == switcher.activeFile;
    if (!owned) return const SyncStatus();

    final store = SyncStore(db, clock: ref.read(clockProvider));
    final counts = store.watchCounts().listen((c) {
      if (_generation != generation) return;
      final grew = c.pending > state.counts.pending;
      state = state.copyWith(counts: c);
      if (grew) requestSync(); // local mutation → debounced sync
    });
    ref.onDispose(counts.cancel);

    Future<void>(() async {
      // Phase 04 account workspaces get their owner on first use (never another account's).
      if (!await switcher.bindOwner(userId) || _generation != generation) return;
      final last = await store.lastSyncedAt();
      if (_generation == generation) {
        state = state.copyWith(lastSyncedAt: last);
        await syncNow(); // app start, session restore, account/workspace switch
      }
    });
    return const SyncStatus(active: true);
  }

  /// Debounced trigger (local changes, app resume, reconnection retries). [userInitiated]
  /// skips the retry backoff of waiting operations.
  void requestSync({Duration delay = debounce, bool userInitiated = false}) {
    if (!state.active) return;
    _debounce?.cancel();
    _debounce = Timer(delay, () => unawaited(syncNow(userInitiated: userInitiated)));
  }

  /// Runs now, or once more after the current run (single-flight per workspace).
  /// [userInitiated] ("Sync now", returning to the app) sends waiting operations at once
  /// instead of waiting for their retry backoff.
  Future<void> syncNow({bool userInitiated = false}) async {
    if (!state.active) return;
    if (userInitiated) {
      await SyncStore(
        ref.read(appDatabaseProvider),
        clock: ref.read(clockProvider),
      ).makePendingDue();
    }
    return _start();
  }

  Future<void> _start() {
    if (_running != null) {
      _rerun = true;
      return _running!;
    }
    final run = _run();
    _running = run;
    return run.whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
  }

  Future<void> _run() async {
    final generation = _generation;
    final userId = ref.read(accountControllerProvider).user?.id;
    if (userId == null) return;
    final store = SyncStore(ref.read(appDatabaseProvider), clock: ref.read(clockProvider));
    final account = ref.read(accountControllerProvider.notifier);
    bool current() =>
        _generation == generation && ref.read(accountControllerProvider).user?.id == userId;

    final engine = SyncEngine(
      store: store,
      api: ref.read(syncApiProvider),
      isCurrent: current,
      token: ({required bool refresh}) async {
        if (refresh) await account.refreshAccessToken();
        return account.accessTokenFor(userId);
      },
    );
    do {
      _rerun = false;
      state = state.copyWith(running: true);
      SyncRunResult result;
      try {
        result = await engine.run();
      } on Object catch (error) {
        // Local database closed by a workspace switch, or an unexpected failure:
        // nothing is lost (operations stay in the outbox).
        debugPrint('LifePilot sync run failed: ${error.runtimeType}');
        result = current() ? SyncRunResult.serverError : SyncRunResult.cancelled;
      }
      if (!current()) return;
      final last = await store.lastSyncedAt();
      state = state.copyWith(running: false, lastResult: result, lastSyncedAt: last);
      await _scheduleRetry(store, result);
    } while (_rerun && current());
  }

  Future<void> _scheduleRetry(SyncStore store, SyncRunResult result) async {
    _retry?.cancel();
    final failed = result == SyncRunResult.offline || result == SyncRunResult.serverError;
    _failures = failed ? _failures + 1 : 0;
    Duration? wait;
    final next = await store.nextRetryAt();
    if (next != null) {
      wait = next.difference(ref.read(clockProvider)().toUtc());
    } else if (failed) {
      // Pull-only failure: back off 30 s → 15 min. Retrying is also how a restored
      // connection is noticed; connectivity is never taken as proof of reachability.
      wait = Duration(seconds: min(900, 30 * pow(2, _failures - 1).toInt()));
    }
    if (wait == null) return;
    _retry = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(syncNow()));
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncStatus>(SyncController.new);
