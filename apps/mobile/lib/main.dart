import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'core/auth/session_store.dart';
import 'core/data/app_database.dart';
import 'core/data/workspace.dart';
import 'core/preferences/preferences_store.dart';
import 'core/theme/app_system_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSystemUi.enableEdgeToEdge();
  final prefs = SharedPreferencesStore(await SharedPreferences.getInstance());

  // A stored session decides which local workspace opens. Unreadable secure storage
  // means "signed out"; it never blocks guest mode.
  final sessionStore = SecureSessionStore();
  StoredSession? restored;
  try {
    restored = await sessionStore.read();
  } on Object catch (error) {
    debugPrint('LifePilot secure storage unavailable: ${error.runtimeType}');
  }
  final registry = WorkspaceRegistry(prefs);
  final file = restored == null
      ? registry.guestFile
      : registry.accountFile(restored.identity.userId) ?? registry.guestFile;

  // Opens (or creates) the workspace database; never resets existing data.
  final workspace = await loadWorkspace(file, AppDatabase.open(name: file));
  runApp(
    ProviderScope(
      overrides: [
        preferencesStoreProvider.overrideWithValue(prefs),
        sessionStoreProvider.overrideWithValue(sessionStore),
        restoredSessionProvider.overrideWithValue(restored),
        ...workspaceOverrides(workspace),
      ],
      child: const LifePilotApp(),
    ),
  );
}
