// Screen-level tests: Today, forms and validation, habits, coach, insights,
// responsive behavior and basic accessibility.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

Future<void> _enter(WidgetTester tester, Key key, String text) async {
  await tester.enterText(find.byKey(key), text);
  await tester.pumpAndSettle();
}

Future<void> _addTask(WidgetTester tester, String title) async {
  await scrollAndTap(tester, find.byKey(const Key('qa-task')));
  await _enter(tester, const Key('task-title'), title);
  await tester.tap(find.byKey(const Key('task-save')));
  await tester.pumpAndSettle();
  // Back to the top of Today, where the progress card lives.
  await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
  await tester.pumpAndSettle();
}

void main() {
  group('Today', () {
    testWidgets('greeting follows local time', (tester) async {
      await pumpLifeApp(tester, now: DateTime(2026, 11, 21, 20, 15));
      expect(find.text('Good evening'), findsOneWidget);
      expect(find.text('Saturday, November 21'), findsOneWidget);
    });

    testWidgets('greets by name when one is set', (tester) async {
      await pumpLifeApp(tester, prefs: {'pref.display_name': 'Aziza'});
      expect(find.text('Good morning, Aziza'), findsOneWidget);
    });

    testWidgets('empty states are honest and AI preview is a transparent placeholder', (
      tester,
    ) async {
      await pumpLifeApp(tester);
      expect(find.text('No tasks planned for today yet.'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('AI insight'), 300);
      expect(find.text('Not available yet'), findsWidgets);
    });

    testWidgets('unavailable quick actions explain themselves', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-focus')));
      expect(find.text('Focus sessions are planned for a later update.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await scrollAndTap(tester, find.byKey(const Key('qa-activity')));
      expect(find.text('Activity journaling is planned for a later update.'), findsOneWidget);
    });

    testWidgets('adding and completing a task updates progress', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpLifeApp(tester);
      await _addTask(tester, 'Write weekly report');
      expect(find.text('Write weekly report'), findsWidgets);
      expect(find.text('0 of 1 tasks done'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Mark “Write weekly report” as done').first);
      await tester.pumpAndSettle();
      expect(find.text('1 of 1 tasks done'), findsOneWidget);
      expect(find.text('Nice work — task completed'), findsOneWidget);
      semantics.dispose();
    });
  });

  group('task form', () {
    testWidgets('title is required', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-task')));
      await tester.tap(find.byKey(const Key('task-save')));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a title.'), findsOneWidget);
      expect(find.text('New task'), findsOneWidget); // still on the form
    });

    testWidgets('detail view, edit and delete with undo', (tester) async {
      await pumpLifeApp(tester);
      await _addTask(tester, 'Call the bank');
      await tester.tap(find.text('Call the bank').first);
      await tester.pumpAndSettle();
      expect(find.text('Task'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      await _enter(tester, const Key('task-title'), 'Call the bank at 10');
      await tester.tap(find.byKey(const Key('task-save')));
      await tester.pumpAndSettle();
      expect(find.text('Call the bank at 10'), findsOneWidget);

      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this task?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Task deleted'), findsOneWidget);
      expect(find.text('0 of 1 tasks done'), findsNothing);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Call the bank at 10'), findsWidgets);
    });

    testWidgets('unknown task deep link shows not found', (tester) async {
      await pumpLifeApp(tester);
      unawaited(GoRouter.of(tester.element(find.byType(NavigationBar))).push('/tasks/x'));
      await tester.pumpAndSettle();
      expect(find.text('Not found'), findsOneWidget);
    });
  });

  group('goals', () {
    testWidgets('title is required; created goal shows milestone-based progress', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-goal')));
      await tester.tap(find.byKey(const Key('goal-save')));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a title.'), findsOneWidget);

      await _enter(tester, const Key('goal-title'), 'Run a 10 km race');
      await _enter(tester, const Key('goal-milestone-input'), 'Run 5 km');
      await tester.tap(find.byKey(const Key('goal-milestone-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('goal-save')));
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.text('1 active goal'));
      expect(find.text('Run a 10 km race'), findsOneWidget);
      expect(find.text('0 of 1 milestones'), findsOneWidget);

      await tester.tap(find.text('Run a 10 km race'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Milestone “Run 5 km”'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 1 milestones'), findsWidgets);
      expect(find.text('Achieved'), findsNothing); // never auto-completed
      semantics.dispose();
    });

    testWidgets('a goal without milestones shows no fake progress', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-goal')));
      await _enter(tester, const Key('goal-title'), 'Read more');
      await tester.tap(find.byKey(const Key('goal-save')));
      await tester.pumpAndSettle();
      await scrollAndTap(tester, find.text('1 active goal'));
      expect(find.text('No milestones yet — add one to track progress'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });
  });

  group('habits', () {
    testWidgets('name and at least one day are required', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-habit')));
      await tester.tap(find.text('Every day'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('habit-save')));
      await tester.pumpAndSettle();
      expect(find.text('Please name your habit.'), findsOneWidget);
      expect(find.text('Choose at least one day.'), findsOneWidget);
    });

    testWidgets('create, check off today, and see supportive history', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-habit')));
      await _enter(tester, const Key('habit-name'), 'Read 10 pages');
      await tester.tap(find.byKey(const Key('habit-save')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Read 10 pages'), 300);
      expect(find.text('No streak yet'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Mark “Read 10 pages” done today'));
      await tester.pumpAndSettle();
      expect(find.text('1-day streak'), findsOneWidget);

      await tester.tap(find.text('Read 10 pages'));
      await tester.pumpAndSettle();
      expect(find.text('This week'), findsOneWidget);
      expect(find.text('Not recorded'), findsOneWidget); // legend: neutral, not failure
      expect(find.text('Missed'), findsOneWidget);
      semantics.dispose();
    });
  });

  group('AI coach', () {
    testWidgets('unavailable state is explicit and nothing can be sent', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'AI Coach');
      expect(find.byKey(const Key('coach-not-connected')), findsOneWidget);
      expect(find.text("AI Coach isn't connected yet"), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
      // Capabilities are listed as future items, not as tappable prompts.
      expect(find.text('Help me plan my day.'), findsOneWidget);
      expect(find.text('What should I focus on?'), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);

      final input = tester.widget<TextField>(find.byKey(const Key('coach-input')));
      expect(input.enabled, isFalse);
      expect(find.text('Messaging opens when the AI Coach is connected'), findsOneWidget);
      expect(tester.widget<IconButton>(find.byKey(const Key('coach-send'))).onPressed, isNull);
      expect(tester.widget<IconButton>(find.byKey(const Key('coach-voice'))).onPressed, isNull);

      await tester.tap(find.text('Help me plan my day.'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('coach-error')), findsNothing); // nothing was sent
      expect(find.text('Help me plan my day.'), findsOneWidget);
    });
  });

  group('insights', () {
    testWidgets('empty state without data, real numbers with data', (tester) async {
      await pumpLifeApp(tester);
      await tapTab(tester, 'Insights');
      expect(find.text('No insights yet'), findsOneWidget);

      await tapTab(tester, 'Today');
      await _addTask(tester, 'Stretch');
      await tapTab(tester, 'Insights');
      expect(find.text('No insights yet'), findsNothing);
      expect(find.text('0 of 1 tasks done'), findsOneWidget);
    });
  });

  group('responsive & accessibility', () {
    for (final (name, size) in [
      ('small phone', const Size(320, 568)),
      ('landscape phone', const Size(800, 360)),
      ('tablet', const Size(1024, 1366)),
    ]) {
      testWidgets('$name at 200% text renders all tabs without overflow', (tester) async {
        await pumpLifeApp(tester, size: size, textScale: 2);
        final nav = size.width >= 840 ? NavigationRail : NavigationBar;
        for (final label in ['Planner', 'AI Coach', 'Insights', 'Profile', 'Today']) {
          await tester.tap(find.descendant(of: find.byType(nav), matching: find.text(label)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
    }

    testWidgets('onboarding fits a small phone at 200% text', (tester) async {
      await pumpLifeApp(tester, onboarded: false, size: const Size(320, 568), textScale: 2);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('onboarding-next')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });

    for (final mode in ['light', 'dark']) {
      testWidgets('Today meets tap-target, labeling and contrast guidelines ($mode)', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpLifeApp(tester, prefs: {'pref.theme_mode': mode});
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets('reduced motion still renders and navigates', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpLifeApp(tester);
      await _addTask(tester, 'Quiet task');
      expect(find.text('Quiet task'), findsWidgets);
    });
  });
}
