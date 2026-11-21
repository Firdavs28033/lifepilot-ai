// Phase 02.1 UI refinements: single primary actions, compact transparency
// notice, grouped settings with sheets, honest AI states, first-use CTAs,
// navigation styling, and long-locale / large-text layouts.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/core/theme/app_spacing.dart';
import 'package:lifepilot/core/theme/app_theme.dart';
import 'package:lifepilot/features/coach/application/coach_controller.dart';
import 'package:lifepilot/features/coach/domain/ai_coach_service.dart';
import 'package:lifepilot/features/planner/data/task_repository.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

/// Test-only connected coach: echoes a fixed reply so the conversation UI
/// (bubbles, composer) can be exercised. Never shipped in the app.
class _FakeConnectedCoach implements AiCoachService {
  @override
  bool get isAvailable => true;

  @override
  Future<CoachMessage> reply(List<CoachMessage> history) async =>
      CoachMessage(id: 'reply', role: CoachRole.assistant, text: 'Test reply', createdAt: testNow);
}

void main() {
  group('Planner', () {
    testWidgets('one primary add action and a compact local-storage notice', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Planner');
      expect(find.text('Add task'), findsOneWidget); // the FAB only
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.text('Nothing planned'), findsOneWidget);

      // Full explanation is one tap away, not an inline banner.
      const full =
          'Your tasks, goals and habits are saved on this device and work without internet. '
          'They are not synced or backed up yet, so uninstalling the app or clearing its '
          'storage deletes them.';
      expect(find.text(full), findsNothing);
      await tester.tap(find.text('Saved on this device · works offline'));
      await tester.pumpAndSettle();
      expect(find.text('About your data'), findsOneWidget);
      expect(find.text(full), findsOneWidget);
    });

    testWidgets('selecting a day from the strip updates the day heading', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Planner');
      expect(find.text('Saturday, November 21'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Friday, November 20'));
      await tester.pumpAndSettle();
      expect(find.text('Friday, November 20'), findsWidgets);
    });

    testWidgets('Goals and Habits also expose a single add action', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.text('No active goals'));
      expect(find.text('Add goal'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      unawaited(GoRouter.of(tester.element(find.byType(NavigationBar))).push('/habits'));
      await tester.pumpAndSettle();
      expect(find.text('Add habit'), findsOneWidget);
    });
  });

  group('Today', () {
    testWidgets('first-use CTA, then a prominent priorities card', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpLifeApp(tester);
      await tester.tap(find.byKey(const Key('today-first-task')));
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('task-title')), 'Draft plan');
      await tester.tap(find.byKey(const Key('task-save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('today-first-task')), findsNothing);
      expect(find.text("Today's priorities"), findsOneWidget);
      // The rank is merged into the tappable row's label.
      expect(find.bySemanticsLabel(RegExp('Priority 1')), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Mark “Draft plan” as done').first);
      await tester.pumpAndSettle();
      expect(find.text('All priorities done. Well done.'), findsOneWidget);
      expect(find.text('1 of 1 tasks done'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('create shortcuts have full accessible labels; later features are marked', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpLifeApp(tester);
      expect(find.bySemanticsLabel('Add task'), findsOneWidget);
      expect(find.bySemanticsLabel('Add goal'), findsOneWidget);
      expect(find.bySemanticsLabel('Add habit'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Coming soon'), 300);
      expect(find.text('Soon'), findsNWidgets(2));
      semantics.dispose();
    });
  });

  group('AI Coach (connected, test double)', () {
    testWidgets('conversation UI stays ready for a real service', (tester) async {
      await pumpLifeApp(
        tester,
        overrides: [aiCoachServiceProvider.overrideWithValue(_FakeConnectedCoach())],
      );
      await tapTab(tester, 'AI Coach');
      expect(find.byKey(const Key('coach-not-connected')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('coach-input'))).enabled, isTrue);

      // User-authored text is shown as written, even in another language.
      await tester.enterText(find.byKey(const Key('coach-input')), 'Привет, как дела?');
      await tester.tap(find.byKey(const Key('coach-send')));
      await tester.pumpAndSettle();
      expect(find.text('Привет, как дела?'), findsOneWidget);
      expect(find.text('Test reply'), findsOneWidget);
    });
  });

  group('Insights', () {
    testWidgets('empty state offers task and habit actions', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Insights');
      expect(find.text('No insights yet'), findsOneWidget);
      await tester.tap(find.text('Plan a task'));
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start a habit'));
      await tester.pumpAndSettle();
      expect(find.text('New habit'), findsOneWidget);
    });
  });

  group('Profile', () {
    testWidgets('week start picks from a sheet and persists', (tester) async {
      final store = await pumpLifeApp(tester);
      await tapTab(tester, 'Profile');
      await scrollAndTap(tester, find.byKey(const Key('profile-week-start')));
      expect(find.text('First day of week'), findsWidgets);
      await tester.tap(find.byKey(const Key('week-start-monday')));
      await tester.pumpAndSettle();
      expect(store.values[PreferenceKeys.weekStart], 'monday');
      expect(find.text('Monday'), findsOneWidget);
    });

    testWidgets('time format and reminder persist; placeholders are marked', (tester) async {
      final store = await pumpLifeApp(tester);
      await tapTab(tester, 'Profile');
      await scrollAndTap(tester, find.text('24-hour'));
      expect(store.values[PreferenceKeys.timeFormat], 'h24');
      await scrollAndTap(tester, find.byKey(const Key('pref-reminder')));
      expect(store.values[PreferenceKeys.dailyReviewReminder], isTrue);
      await tester.scrollUntilVisible(find.text('AI memory'), 300);
      expect(find.text('Coming later'), findsNWidgets(3));
    });

    testWidgets('display name edit updates the identity card and greeting', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Profile');
      await tester.tap(find.byKey(const Key('profile-name')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('profile-name-input')), 'Aziza');
      await tester.tap(find.byKey(const Key('profile-name-save')));
      await tester.pumpAndSettle();
      expect(find.text('Aziza'), findsOneWidget);
      await tapTab(tester, 'Today');
      expect(find.text('Good morning, Aziza'), findsOneWidget);
    });
  });

  group('Rendered values keep their meaning', () {
    testWidgets('task time range reads start → end; insights trend and review', (tester) async {
      await pumpLifeApp(
        tester,
        seed: (db) async {
          final repo = DriftTaskRepository(db);
          await repo.upsert(
            PlannerTask(
              id: 'a',
              title: 'Deep work',
              start: DateTime(2026, 11, 21, 9),
              end: DateTime(2026, 11, 21, 10, 30),
              completed: true,
            ),
          );
          await repo.upsert(
            PlannerTask(id: 'b', title: 'Email', start: DateTime(2026, 11, 21, 12)),
          );
        },
      );
      await tapTab(tester, 'Planner');
      expect(find.text('9:00 AM – 10:30 AM'), findsOneWidget);

      await tapTab(tester, 'Insights');
      expect(find.text('1 tasks done this week · 0 last week'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('Today: 1 of 2 tasks'), 300);
      expect(find.text('Today: 1 of 2 tasks and 0 of 0 habits done.'), findsOneWidget);
    });
  });

  group('Navigation styling', () {
    test('bottom bar uses consistent icon size, compact height and pill indicator', () {
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        final nav = theme.navigationBarTheme;
        expect(nav.height, 64);
        expect(nav.indicatorShape, isA<StadiumBorder>());
        final selected = nav.iconTheme!.resolve({WidgetState.selected})!;
        final idle = nav.iconTheme!.resolve({})!;
        expect(selected.size, AppSizes.iconLg);
        expect(idle.size, AppSizes.iconLg);
        expect(selected.color, isNot(idle.color));
      }
    });

    testWidgets('navigation bar sits above the gesture inset without extra padding', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.resetPadding);
      await pumpLifeApp(tester);
      final bar = tester.getRect(find.byType(NavigationBar));
      expect(bar.bottom, 860);
      expect(bar.height, 64 + 48); // 64 dp bar + gesture inset, nothing extra
    });
  });

  group('Long translations and large text', () {
    for (final (name, size) in [
      ('small phone', const Size(320, 568)),
      ('Galaxy S25 Ultra', const Size(412, 891)),
    ]) {
      for (final locale in const [Locale('ru'), Locale('uz')]) {
        testWidgets('$name · ${locale.languageCode} · 200% text: every tab renders cleanly', (
          tester,
        ) async {
          await pumpLifeApp(tester, size: size, textScale: 2, deviceLocale: locale);
          final labels = locale.languageCode == 'ru'
              ? ['Планер', 'AI-коуч', 'Аналитика', 'Профиль', 'Сегодня']
              : ['Reja', 'Murabbiy', 'Tahlil', 'Profil', 'Bugun'];
          for (final label in labels) {
            await tapTab(tester, label);
            expect(tester.takeException(), isNull);
          }
        });
      }
    }
  });

  group('Accessibility guidelines on refined screens', () {
    for (final mode in ['light', 'dark']) {
      for (final tab in ['Planner', 'AI Coach', 'Insights', 'Profile']) {
        testWidgets('$tab ($mode) meets tap-target, label and contrast guidelines', (tester) async {
          final handle = tester.ensureSemantics();
          await pumpLifeApp(tester, prefs: {PreferenceKeys.themeMode: mode});
          await tapTab(tester, tab);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        });
      }
    }
  });
}
