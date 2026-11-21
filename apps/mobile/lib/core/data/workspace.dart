import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../preferences/preferences_store.dart';

/// Local data ownership. Each workspace is a separate SQLite file:
///
/// * the guest workspace (initially the original `lifepilot.sqlite`);
/// * one workspace per account that has signed in on this device.
///
/// Files are never moved, merged, renamed or deleted here: "use with my account"
/// re-assigns the existing guest file to the account and starts a new, empty guest
/// file. Only file names (and the server's opaque user id) are stored, as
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

  /// "Use with my account": the current guest data becomes the account's.
  Future<String> adoptGuestWorkspace(String userId) async {
    final file = guestFile;
    await _prefs.setString('$_accountPrefix$userId', file);
    await _prefs.setString(_guestKey, 'lifepilot_guest_${_id()}');
    return file;
  }

  /// "Keep separate": the account starts with its own empty workspace.
  Future<String> createAccountWorkspace(String userId) async {
    final file = 'lifepilot_acct_${_id()}';
    await _prefs.setString('$_accountPrefix$userId', file);
    return file;
  }

  String _id() => List.generate(12, (_) => _random.nextInt(36).toRadixString(36)).join();
}

final workspaceRegistryProvider = Provider<WorkspaceRegistry>(
  (ref) => WorkspaceRegistry(ref.watch(preferencesStoreProvider)),
);

/// Switches the open local database. Implemented by the app layer, which knows how
/// to preload every feature's data (see `app/workspace_controller.dart`).
abstract interface class WorkspaceSwitcher {
  /// File name of the open workspace.
  String get activeFile;

  /// True when the open workspace holds any tasks, goals or habits.
  bool get activeHasData;

  Future<void> activate(String file);
}

final workspaceSwitcherProvider = Provider<WorkspaceSwitcher>(
  (ref) => throw UnimplementedError('workspaceSwitcherProvider must be overridden'),
);
