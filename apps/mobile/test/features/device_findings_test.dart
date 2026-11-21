// Regressions for issues found on a Galaxy S25 Ultra during the Phase 03 device test:
//  1. The Uzbek coach tab label wrapped onto two lines (the default test font hid it,
//     so these checks render with the real Roboto font).
//  2. Back on a form silently discarded unsaved edits.

import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

Future<void> _loadRealFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  expect(root, isNotNull, reason: 'flutter test sets FLUTTER_ROOT');
  final dir = '$root/bin/cache/artifacts/material_fonts';
  final roboto = FontLoader('Roboto');
  for (final w in ['regular', 'medium', 'bold']) {
    roboto.addFont(
      Future.value(ByteData.sublistView(File('$dir/roboto-$w.ttf').readAsBytesSync())),
    );
  }
  await roboto.load();
}

/// Number of laid-out lines of a [Text] widget's paragraph (counts line boxes).
int _lines(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final length = paragraph.text.toPlainText().length;
  final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: length));
  return {for (final b in boxes) b.top.round()}.length;
}

void main() {
  group('bottom navigation labels stay on one line (real font)', () {
    for (final (name, width) in [('small phone', 360.0), ('Galaxy S25 Ultra', 412.0)]) {
      for (final (code, labels) in [
        ('en', ['Today', 'Planner', 'AI Coach', 'Insights', 'Profile']),
        ('uz', ['Bugun', 'Reja', 'Murabbiy', 'Tahlil', 'Profil']),
        ('ru', ['Сегодня', 'Планер', 'AI-коуч', 'Аналитика', 'Профиль']),
      ]) {
        for (final scale in [1.0, 2.0]) {
          testWidgets('$name · $code · text ${scale}x', (tester) async {
            await tester.runAsync(_loadRealFonts);
            await pumpLifeApp(
              tester,
              size: Size(width, 800),
              textScale: scale,
              deviceLocale: Locale(code),
            );
            final wrapped = <String>[];
            for (final label in labels) {
              final finder = find.descendant(
                of: find.byType(NavigationBar),
                matching: find.text(label),
              );
              expect(finder, findsOneWidget, reason: label);
              if (_lines(tester, finder) > 1) wrapped.add(label);
            }
            expect(wrapped, isEmpty, reason: 'labels that wrap');
          });
        }
      }
    }

    testWidgets('the full coach name stays available as tooltip', (tester) async {
      await pumpLifeApp(tester, deviceLocale: const Locale('uz'));
      expect(
        find.byWidgetPredicate(
          (w) => w is NavigationDestination && w.label == 'Murabbiy' && w.tooltip == 'AI murabbiy',
        ),
        findsOneWidget,
      );
    });
  });

  group('leaving a form with unsaved edits asks first', () {
    testWidgets('untouched form closes without a prompt', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-task')));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byKey(const Key('today-greeting')), findsOneWidget);
    });

    testWidgets('task form: keep editing, then discard (app-bar and system back)', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-task')));
      await tester.enterText(find.byKey(const Key('task-title')), 'Unsaved idea');
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsOneWidget);
      expect(find.text('Unsaved idea'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('today-greeting')), findsOneWidget);
      expect(find.text('Unsaved idea'), findsNothing); // nothing was saved
    });

    testWidgets('saving closes the form without a prompt', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-task')));
      await tester.enterText(find.byKey(const Key('task-title')), 'Saved idea');
      await tester.tap(find.byKey(const Key('task-save')));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('Saved idea'), findsWidgets);
    });

    testWidgets('goal and habit forms are guarded too', (tester) async {
      await pumpLifeApp(tester);
      await scrollAndTap(tester, find.byKey(const Key('qa-goal')));
      await tester.enterText(find.byKey(const Key('goal-title')), 'Draft goal');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.byKey(const Key('qa-habit')));
      await tester.tap(find.byKey(const Key('habit-day-1')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
    });
  });

  testWidgets('form content stays above the system navigation bar (edge-to-edge)', (tester) async {
    // Larger than the list's own 48 dp end padding, so only the inset handling can pass.
    tester.view.padding = const FakeViewPadding(bottom: 80);
    addTearDown(tester.view.resetPadding);
    await pumpLifeApp(tester, size: const Size(400, 860));
    await scrollAndTap(tester, find.byKey(const Key('qa-task')));
    // Scroll to the end of the form.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    final save = tester.getRect(find.widgetWithText(FilledButton, 'Save'));
    expect(save.bottom, lessThanOrEqualTo(860 - 80), reason: 'Save must not sit under the nav bar');
  });

  testWidgets('tab screens do not add the inset twice', (tester) async {
    tester.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.resetPadding);
    await pumpLifeApp(tester, size: const Size(400, 860));
    final list = tester.widget<ListView>(find.byType(ListView).first);
    expect((list.padding! as EdgeInsets).bottom, 48, reason: 'only AppSpacing.xxxl');
  });
}
