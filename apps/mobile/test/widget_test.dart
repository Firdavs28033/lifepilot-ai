// App-level widget tests: onboarding, navigation, theme, language, system status.
//
// Kept at test/widget_test.dart on purpose: `flutter create .` does not
// overwrite an existing file at this path.

import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/features/foundation/data/backend_status_repository.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_app.dart';

ThemeData _activeTheme(WidgetTester tester) => Theme.of(tester.element(find.byType(NavigationBar)));

void main() {
  group('onboarding', () {
    testWidgets('first launch shows onboarding; skip lands on Today and is remembered', (
      tester,
    ) async {
      final store = await pumpLifeApp(tester, onboarded: false);
      expect(find.text('Take control of your life.'), findsOneWidget);
      expect(
        find.text('Your intelligent companion for a better, more organized life.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('onboarding-skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('today-greeting')), findsOneWidget);
      expect(store.values[PreferenceKeys.onboardingCompleted], isTrue);
    });

    testWidgets('full flow saves interests and preferences', (tester) async {
      final store = await pumpLifeApp(tester, onboarded: false);
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      expect(find.text('What would you like to focus on?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('interest-learning')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      expect(find.text('How LifePilot helps'), findsOneWidget);
      expect(find.text('Learn new skills'), findsOneWidget); // personalised focus badge

      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      expect(find.text('Make it yours'), findsOneWidget);
      // Last step has no Skip; there is no notification permission request.
      expect(find.byKey(const Key('onboarding-skip')), findsNothing);

      await tester.tap(find.text('Sunday'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('today-greeting')), findsOneWidget);
      expect(store.values[PreferenceKeys.interests], ['learning']);
      expect(store.values[PreferenceKeys.weekStart], 'sunday');
    });

    testWidgets('system back on a later step returns to the previous step', (tester) async {
      await pumpLifeApp(tester, onboarded: false);
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Take control of your life.'), findsOneWidget);
    });
  });

  group('navigation', () {
    testWidgets('five tabs with labels; each opens its screen', (tester) async {
      await pumpLifeApp(tester);
      for (final label in ['Today', 'Planner', 'AI Coach', 'Insights', 'Profile']) {
        expect(
          find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
          findsOneWidget,
        );
      }
      await tapTab(tester, 'Planner');
      expect(find.byKey(const Key('planner-view')), findsOneWidget);
      await tapTab(tester, 'AI Coach');
      expect(find.text('LifePilot Coach'), findsOneWidget);
      await tapTab(tester, 'Insights');
      expect(find.byKey(const Key('insights-empty')), findsOneWidget);
      await tapTab(tester, 'Profile');
      expect(find.byKey(const Key('profile-name')), findsOneWidget);
    });

    testWidgets('tabs keep their state when switching', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Planner');
      await tester.tap(find.text('Week'));
      await tester.pumpAndSettle();
      expect(find.text('No tasks'), findsWidgets);

      await tapTab(tester, 'Insights');
      await tapTab(tester, 'Planner');
      expect(find.text('No tasks'), findsWidgets); // still in week view
    });

    testWidgets('back on a non-Today tab returns to Today', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Insights');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('today-greeting')), findsOneWidget);
    });

    testWidgets('wide screens use a navigation rail', (tester) async {
      await pumpLifeApp(tester, size: const Size(1100, 800));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });

    testWidgets('notifications and goal routes open from Today', (tester) async {
      await pumpLifeApp(tester);
      await tester.tap(find.byTooltip('Notifications'));
      await tester.pumpAndSettle();
      expect(find.text('No notifications'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.text('No active goals'));
      expect(find.text('No goals yet'), findsOneWidget);
    });
  });

  group('theme', () {
    testWidgets('switches between light and dark and persists', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final store = await pumpLifeApp(tester);
      expect(_activeTheme(tester).brightness, Brightness.light);

      await tapTab(tester, 'Profile');
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(_activeTheme(tester).brightness, Brightness.dark);
      expect(store.values[PreferenceKeys.themeMode], 'dark');

      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();
      expect(_activeTheme(tester).brightness, Brightness.light);
    });

    testWidgets('system theme follows platform brightness', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await pumpLifeApp(tester);
      expect(_activeTheme(tester).brightness, Brightness.dark);
    });

    testWidgets('stored dark theme is restored on launch', (tester) async {
      await pumpLifeApp(tester, prefs: {PreferenceKeys.themeMode: 'dark'});
      expect(_activeTheme(tester).brightness, Brightness.dark);
    });
  });

  group('language', () {
    testWidgets('compact language row opens a sheet; switching updates the UI at once', (
      tester,
    ) async {
      final store = await pumpLifeApp(tester);
      await tapTab(tester, 'Profile');
      // Compact row, no chips inline.
      expect(find.byKey(const Key('profile-language')), findsOneWidget);
      expect(find.byKey(const Key('locale-ru')), findsNothing);
      expect(find.text('System default'), findsOneWidget);

      await tester.tap(find.byKey(const Key('profile-language')));
      await tester.pumpAndSettle();
      expect(find.text('Choose language'), findsOneWidget);
      await tester.tap(find.byKey(const Key('locale-ru')));
      await tester.pumpAndSettle();
      expect(find.text('Сегодня'), findsOneWidget);
      expect(find.text('Профиль'), findsWidgets);
      expect(find.text('Русский'), findsOneWidget); // current value in the row
      expect(store.values[PreferenceKeys.locale], 'ru');

      await tester.tap(find.byKey(const Key('profile-language')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('locale-uz')));
      await tester.pumpAndSettle();
      expect(find.text('Bugun'), findsOneWidget);
      expect(find.text('Profil'), findsWidgets);
      expect(store.values[PreferenceKeys.locale], 'uz');

      await tester.tap(find.byKey(const Key('profile-language')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('locale-system')));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsWidgets);
      expect(store.values.containsKey(PreferenceKeys.locale), isFalse);
    });

    testWidgets('Russian device locale is used; dates are localized', (tester) async {
      await pumpLifeApp(tester, deviceLocale: const Locale('ru', 'RU'));
      expect(find.text('Доброе утро'), findsOneWidget);
      expect(find.textContaining('ноября'), findsOneWidget);
    });

    testWidgets('unsupported device locale falls back to English', (tester) async {
      await pumpLifeApp(tester, deviceLocale: const Locale('de', 'DE'));
      expect(find.text('Good morning'), findsOneWidget);
    });

    testWidgets('stored language is restored on launch', (tester) async {
      await pumpLifeApp(tester, prefs: {PreferenceKeys.locale: 'uz'});
      expect(find.text('Xayrli tong'), findsOneWidget);
    });
  });

  group('system status (Phase 01 backend check)', () {
    Future<void> open(WidgetTester tester, BackendStatus status) async {
      await pumpLifeApp(tester, backend: status);
      await tapTab(tester, 'Profile');
      await scrollAndTap(tester, find.text('System status'));
    }

    testWidgets('connected', (tester) async {
      await open(tester, BackendStatus.connected);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Version 0.2.0+1'), findsOneWidget);
    });

    testWidgets('degraded', (tester) async {
      await open(tester, BackendStatus.degraded);
      expect(find.text('Reachable, not ready'), findsOneWidget);
    });

    testWidgets('unreachable with retry', (tester) async {
      await open(tester, BackendStatus.unreachable);
      expect(find.text('Unreachable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}
