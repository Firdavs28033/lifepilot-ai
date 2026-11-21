// Widget tests for the Phase 01 foundation screen.
//
// Kept at test/widget_test.dart on purpose: `flutter create .` (used to add
// platform folders) does not overwrite an existing file at this path.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/app/app.dart';
import 'package:lifepilot/core/app_info/app_version_provider.dart';
import 'package:lifepilot/core/widgets/error_view.dart';
import 'package:lifepilot/core/widgets/loading_view.dart';
import 'package:lifepilot/features/foundation/data/backend_status_repository.dart';

Widget _app({BackendStatus status = BackendStatus.connected}) {
  return ProviderScope(
    overrides: [
      appVersionProvider.overrideWith((ref) async => '0.1.0+1'),
      backendStatusProvider.overrideWith((ref) async => status),
    ],
    child: const LifePilotApp(),
  );
}

ThemeData _activeTheme(WidgetTester tester) =>
    Theme.of(tester.element(find.byKey(const Key('theme-selector'))));

void main() {
  setUp(() {
    // Deterministic device locale: English.
    TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.localesTestValue = const [
      Locale('en'),
    ];
  });

  testWidgets('shows name, version and backend status', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('LifePilot AI'), findsOneWidget);
    expect(find.text('Version 0.1.0+1'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
  });

  // Separate tests: re-pumping the same ProviderScope keeps the already
  // resolved FutureProvider value, so each state needs a fresh container.
  testWidgets('shows degraded backend state', (tester) async {
    await tester.pumpWidget(_app(status: BackendStatus.degraded));
    await tester.pumpAndSettle();
    expect(find.text('Reachable, not ready'), findsOneWidget);
  });

  testWidgets('shows unreachable backend state with retry', (tester) async {
    await tester.pumpWidget(_app(status: BackendStatus.unreachable));
    await tester.pumpAndSettle();
    expect(find.text('Unreachable'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('switches between light and dark themes', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(_activeTheme(tester).brightness, Brightness.light);

    await tester.ensureVisible(find.text('Dark'));
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(_activeTheme(tester).brightness, Brightness.dark);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(_activeTheme(tester).brightness, Brightness.light);
  });

  testWidgets('system theme follows platform brightness', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(_activeTheme(tester).brightness, Brightness.dark);
  });

  testWidgets('switches language to Russian and Uzbek', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('locale-ru')));
    await tester.tap(find.byKey(const Key('locale-ru')));
    await tester.pumpAndSettle();
    expect(find.text('Язык'), findsOneWidget);
    expect(find.text('Подключено'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('locale-uz')));
    await tester.tap(find.byKey(const Key('locale-uz')));
    await tester.pumpAndSettle();
    expect(find.text('Til'), findsOneWidget);
    expect(find.text('Ulangan'), findsOneWidget);
  });

  testWidgets('unsupported device locale falls back to English', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de', 'DE')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
  });

  testWidgets('ErrorView shows message and retry', (tester) async {
    var retried = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ErrorView(message: 'Oops', retryLabel: 'Retry', onRetry: () => retried++),
        ),
      ),
    );
    expect(find.text('Oops'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retried, 1);
  });

  testWidgets('LoadingView shows its message', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LoadingView(message: 'Loading…')),
      ),
    );
    expect(find.text('Loading…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
