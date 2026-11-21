import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data_error.dart';

/// Shared write/read discipline for controllers backed by a local repository.
///
/// * The repository stream is the source of truth: every emission replaces state.
/// * A write updates state immediately (responsive UI), then persists. If the write
///   fails, state is reloaded from the database and a [DataError] is reported, so a
///   change is never silently lost or silently shown as saved.
abstract class PersistedListController<T> extends Notifier<List<T>> {
  /// Repository stream of all items.
  Stream<List<T>> watchAll();

  /// One-off reload used to recover after a failed write.
  Future<List<T>> fetchAll();

  /// Snapshot preloaded at startup so the first frame shows stored data.
  List<T> initialItems();

  /// Writes currently in flight. Stream emissions are ignored meanwhile: a query
  /// issued before a write may deliver older rows after the optimistic update.
  var _pendingWrites = 0;

  /// Call from [build].
  List<T> listen() {
    final sub = watchAll().listen(
      (items) {
        if (_pendingWrites == 0) state = items;
      },
      onError: (Object error, StackTrace _) =>
          ref.read(dataErrorProvider.notifier).report(DataErrorKind.loadFailed, error),
    );
    ref.onDispose(sub.cancel);
    return initialItems();
  }

  /// Applies [optimistic] to state, then runs [write]. Completes after the write
  /// and a reload from the database, so callers and tests can rely on durability.
  Future<void> persist(List<T> optimistic, Future<void> Function() write) async {
    state = optimistic;
    _pendingWrites++;
    var failed = false;
    try {
      await write();
    } on Object catch (error) {
      failed = true;
      ref.read(dataErrorProvider.notifier).report(DataErrorKind.saveFailed, error);
    } finally {
      _pendingWrites--;
    }
    // After the last pending write (or any failure), the database is the truth.
    if (_pendingWrites == 0 || failed) {
      try {
        state = await fetchAll();
      } on Object catch (reloadError) {
        ref.read(dataErrorProvider.notifier).report(DataErrorKind.loadFailed, reloadError);
      }
    }
  }
}
