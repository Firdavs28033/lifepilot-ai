import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../preferences/preferences_store.dart';
import 'app_database.dart';

/// Local data ownership. Each workspace is a separate SQLite file:
///
/// * the guest workspace (initially the original `lifepilot.sqlite`);
/// * one workspace per account that has signed in on this device.
///
/// Files are never moved, merged or renamed. A workspace file is deleted only when the
/// user explicitly removes an account's local data (`WorkspaceSwitcher.deleteFile`).
/// Guest data reaches an account only through the consent-based import. Only file names (and the server's opaque user id) are stored, as
/// non-sensitive preferences.
class WorkspaceRegistry {
  WorkspaceRegistry(this._prefs, {Random? random}) : _random = random ?? Random.secure();

  final PreferencesStore _prefs;
  final Random _random;

  static const defaultGuestFile = 'lifepilot';
  static const _guestKey = 'workspace.guest_file';
  static const _accountPrefix = 'workspace.account.';

  String get guestFile => _prefs.getString(_guestKey) ?? defaultGuestFile;

  /// The account's workspace on this device, or null if it never signed in here.
  String? accountFile(String userId) => _prefs.getString('$_accountPrefix$userId');

  /// The account's own workspace. New files live in `accounts/`, which is excluded from
  /// Android backups (`res/xml/backup_rules.xml`). Guest data is never re-assigned to an
  /// account; it can only be imported with explicit consent (Phase 05).
  Future<String> createAccountWorkspace(String userId) async {
    final file = 'accounts/lifepilot_acct_${_id()}';
    await _prefs.setString('$_accountPrefix$userId', file);
    return file;
  }

  /// Forgets the mapping after the account's local workspace was removed.
  Future<void> forgetAccount(String userId) => _prefs.remove('$_accountPrefix$userId');

  String _id() => List.generate(12, (_) => _random.nextInt(36).toRadixString(36)).join();
}

final workspaceRegistryProvider = Provider<WorkspaceRegistry>(
  (ref) => WorkspaceRegistry(ref.watch(preferencesStoreProvider)),
);

/// Switches the open local database. Implemented by the app layer, which knows how
/// to preload every feature's data (see `app/bootstrap.dart`).
abstract interface class WorkspaceSwitcher {
  /// File name of the open workspace.
  String get activeFile;

  /// True when the open workspace holds any tasks, goals or habits.
  bool get activeHasData;

  Future<void> activate(String file);

  /// Binds the open workspace to [userId] (sync owner). False if it belongs to another
  /// account, in which case nothing may be synchronized from it.
  Future<bool> bindOwner(String userId);

  /// Deletes a workspace file that is **not** open. Used only after explicit consent.
  Future<void> deleteFile(String file);
}

/// Opens the database file of a workspace (file-backed or in-memory in tests).
final databaseOpenerProvider = Provider<AppDatabase Function(String file)>(
  (ref) =>
      (file) => AppDatabase.open(name: file),
);

/// Deletes a workspace database file and its SQLite side files.
final workspaceFileDeleterProvider = Provider<Future<void> Function(String file)>(
  (ref) => (file) async {
    final dir = await getApplicationSupportDirectory();
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File('${dir.path}/$file.sqlite$suffix');
      if (f.existsSync()) await f.delete();
    }
  },
);

final workspaceSwitcherProvider = Provider<WorkspaceSwitcher>(
  (ref) => throw UnimplementedError('workspaceSwitcherProvider must be overridden'),
);
