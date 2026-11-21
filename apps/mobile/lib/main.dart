import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'core/data/app_database.dart';
import 'core/preferences/preferences_store.dart';
import 'core/theme/app_system_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSystemUi.enableEdgeToEdge();
  final prefs = await SharedPreferences.getInstance();
  // Opens (or creates) the on-device database; never resets existing data.
  final db = AppDatabase.open();
  final data = await localDataOverrides(db);
  runApp(
    ProviderScope(
      overrides: [
        preferencesStoreProvider.overrideWithValue(SharedPreferencesStore(prefs)),
        ...data,
      ],
      child: const LifePilotApp(),
    ),
  );
}
