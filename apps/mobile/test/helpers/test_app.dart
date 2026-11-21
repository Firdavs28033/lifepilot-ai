import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/app/app.dart';
import 'package:lifepilot/app/bootstrap.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/app_info/app_version_provider.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/core/time/clock.dart';
import 'package:lifepilot/features/foundation/data/backend_status_repository.dart';
import 'package:material_ui/material_ui.dart';

/// In-memory [PreferencesStore] for tests (no plugin, no disk).
class InMemoryPreferencesStore implements PreferencesStore {
  InMemoryPreferencesStore([Map<String, Object>? initial]) : values = {...?initial};

  final Map<String, Object> values;

  @override
  String? getString(String key) => values[key] as String?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  List<String>? getStringList(String key) => (values[key] as List<String>?);

  @override
  Future<void> setString(String key, String value) async => values[key] = value;
  @override
  Future<void> setBool(String key, bool value) async => values[key] = value;
  @override
  Future<void> setInt(String key, int value) async => values[key] = value;
  @override
  Future<void> setStringList(String key, List<String> value) async => values[key] = value;
  @override
  Future<void> remove(String key) async => values.remove(key);
}

/// Saturday 21 November 2026, 09:30 local — a fixed "now" for tests.
final testNow = DateTime(2026, 11, 21, 9, 30);

/// A real SQLite database held in memory, closed when the test ends.
AppDatabase testDatabase() {
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  return db;
}

ProviderContainer testContainer({
  InMemoryPreferencesStore? store,
  DateTime? now,
  AppDatabase? db,
  List<Override> overrides = const [],
}) {
  final database = db ?? testDatabase();
  final container = ProviderContainer(
    overrides: [
      preferencesStoreProvider.overrideWithValue(store ?? InMemoryPreferencesStore()),
      clockProvider.overrideWithValue(() => now ?? testNow),
      appDatabaseProvider.overrideWithValue(database),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Pumps the full app with deterministic dependencies.
///
/// [onboarded] pre-completes onboarding so tests land on Today.
Future<InMemoryPreferencesStore> pumpLifeApp(
  WidgetTester tester, {
  bool onboarded = true,
  DateTime? now,
  Size size = const Size(400, 860),
  double textScale = 1,
  Map<String, Object>? prefs,
  BackendStatus backend = BackendStatus.connected,
  Locale deviceLocale = const Locale('en'),
  List<Override> overrides = const [],
  AppDatabase? db,
  Future<void> Function(AppDatabase db)? seed,
  String workspaceFile = 'lifepilot',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.localesTestValue = [deviceLocale];
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final store = InMemoryPreferencesStore({
    if (onboarded) PreferenceKeys.onboardingCompleted: true,
    ...?prefs,
  });
  // Same startup path as main(): real database + preloaded snapshot.
  final database = db ?? testDatabase();
  // Teardown order (last registered runs first): unmount the app so its database
  // streams are cancelled, let Drift finish, then the database closes.
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
  final data = (await tester.runAsync(() async {
    if (seed != null) await seed(database);
    return localDataOverrides(database, file: workspaceFile);
  }))!;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...data,
        preferencesStoreProvider.overrideWithValue(store),
        clockProvider.overrideWithValue(() => now ?? testNow),
        appVersionProvider.overrideWith((ref) async => '0.2.0+1'),
        backendStatusProvider.overrideWith((ref) async => backend),
        ...overrides,
      ],
      child: const LifePilotApp(),
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

/// Taps a bottom-navigation destination by its label.
Future<void> tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}

/// Scrolls until [finder] is visible in the first scrollable, then taps it.
Future<void> scrollAndTap(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
