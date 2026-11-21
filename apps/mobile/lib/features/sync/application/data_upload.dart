import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/app_database.dart';
import '../../../core/data/workspace.dart';
import '../../../core/sync/sync_codec.dart';
import '../../../core/sync/sync_store.dart';
import '../../account/account.dart';

/// Categories offered on the consent screen (a goal travels with its milestones, a habit
/// with its records).
enum UploadCategory {
  tasks([SyncEntity.task]),
  goals([SyncEntity.goal, SyncEntity.milestone]),
  habits([SyncEntity.habit, SyncEntity.habitRecord]);

  const UploadCategory(this.entityTypes);

  final List<String> entityTypes;
}

/// Where the data comes from: the guest workspace (import) or the open account
/// workspace (rows created before sync existed).
enum UploadSource { guest, device }

/// Counts shown before the user agrees (top-level items: tasks, goals, habits).
typedef UploadPreview = Map<UploadCategory, int>;

/// Explicit, consent-based uploads (docs/SYNC_ARCHITECTURE.md §8–9). Never automatic.
class DataUploadService {
  DataUploadService(this._ref);

  final Ref _ref;

  AppDatabase get _accountDb => _ref.read(appDatabaseProvider);

  String? get _userId => _ref.read(accountControllerProvider).user?.id;

  Future<T> _withGuest<T>(Future<T> Function(AppDatabase guest) body) async {
    final registry = _ref.read(workspaceRegistryProvider);
    final guest = _ref.read(databaseOpenerProvider)(registry.guestFile);
    try {
      return await body(guest);
    } finally {
      await guest.close();
    }
  }

  Future<UploadPreview> preview(UploadSource source) async {
    Future<UploadPreview> count(Map<String, List<String>> rows) async => {
      UploadCategory.tasks: rows[SyncEntity.task]?.length ?? 0,
      UploadCategory.goals: rows[SyncEntity.goal]?.length ?? 0,
      UploadCategory.habits: rows[SyncEntity.habit]?.length ?? 0,
    };
    if (source == UploadSource.device) return count(await SyncStore(_accountDb).unsyncedRows());
    return _withGuest((guest) async => count(await _guestRows(guest)));
  }

  Future<Map<String, List<String>>> _guestRows(AppDatabase guest) async => {
    for (final type in SyncEntity.all) type: (await SyncCodec.versions(guest, type)).keys.toList(),
  };

  /// Copies the selected guest data into the account workspace (guest data stays) and
  /// enqueues it for upload, in one local transaction. Re-running is harmless: existing
  /// rows are skipped and operation ids are deterministic.
  Future<int> importGuest(Set<UploadCategory> categories) async {
    final userId = _userId;
    if (userId == null) return 0;
    final types = {for (final c in categories) ...c.entityTypes};
    return _withGuest((guest) async {
      final rows = await _guestRows(guest);
      final target = _accountDb;
      final store = SyncStore(target);
      if (await store.owner() != userId) return 0;
      final selected = <String, List<String>>{};
      final snapshots = <String, Map<String, Object?>>{};
      for (final type in SyncEntity.all.where(types.contains)) {
        for (final id in rows[type]!) {
          final snap = await SyncCodec.read(guest, type, id);
          if (snap.data == null) continue;
          snapshots['$type:$id'] = snap.data!;
          (selected[type] ??= []).add(id);
        }
      }
      return target.transaction(() async {
        final existing = {
          for (final type in SyncEntity.all)
            for (final id in (await SyncCodec.versions(target, type)).keys) '$type:$id',
        };
        final toUpload = <String, List<String>>{};
        for (final type in SyncEntity.all) {
          for (final id in selected[type] ?? const <String>[]) {
            final key = '$type:$id';
            if (!existing.contains(key)) {
              if (!await SyncCodec.write(target, type, id, snapshots[key]!, 0)) continue;
            }
            (toUpload[type] ??= []).add(id);
          }
        }
        return store.enqueueUploads(toUpload, userId);
      });
    });
  }

  /// Uploads this device's never-synced rows of the account workspace.
  Future<int> uploadDevice(Set<UploadCategory> categories) async {
    final userId = _userId;
    if (userId == null) return 0;
    final store = SyncStore(_accountDb);
    if (await store.owner() != userId) return 0;
    final types = {for (final c in categories) ...c.entityTypes};
    final rows = await store.unsyncedRows();
    return store.enqueueUploads({
      for (final e in rows.entries)
        if (types.contains(e.key)) e.key: e.value,
    }, userId);
  }
}

final dataUploadServiceProvider = Provider<DataUploadService>(DataUploadService.new);
