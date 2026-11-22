// Prompt 006.1: interactive recommendation cards. Scripted fake API only; nothing here
// reaches a server or an AI provider.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/core/theme/app_theme.dart';
import 'package:lifepilot/features/account/application/account_controller.dart';
import 'package:lifepilot/features/ai/ai.dart';
import 'package:lifepilot/l10n/generated/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_account.dart';
import '../../helpers/fake_ai.dart';
import '../../helpers/test_app.dart';

Map<String, dynamic> english() => proposalJson(
  'p-eng',
  summary: 'Practise English for 25 minutes',
  explanation: 'You set a goal to improve your English.',
  evidence: ['Goal: Improve English (active)'],
  payload: {
    'title': 'English practice',
    'scheduled_date': '2026-11-23',
    'start_minute': 1080,
    'end_minute': 1105,
    'priority': 'medium',
    'category': 'learning',
  },
);

Map<String, dynamic> reschedule() => proposalJson(
  'p-move',
  type: 'reschedule_task',
  summary: 'Move the report to the morning',
  payload: {
    'task_id': 'task-1',
    'scheduled_date': '2026-11-23',
    'start_minute': 540,
    'end_minute': 600,
    'base_version': 3,
  },
  validation: {
    'ok': true,
    'issues': <Object>[],
    'alternatives': <Object>[],
    'current': {
      'title': 'Important report',
      'scheduled_date': '2026-11-23',
      'start_minute': 900,
      'end_minute': 960,
      'priority': 'high',
      'version': 3,
    },
  },
);

Map<String, dynamic> overlapping() => proposalJson(
  'p-clash',
  status: 'conflict',
  summary: 'Evening study',
  payload: {
    'title': 'Study',
    'scheduled_date': '2026-11-23',
    'start_minute': 1080,
    'end_minute': 1110,
    'priority': 'medium',
  },
  validation: {
    'ok': false,
    'issues': [
      {
        'code': 'overlap',
        'with': [
          {'title': 'Gym', 'start_minute': 1080, 'end_minute': 1140},
        ],
      },
    ],
    'alternatives': [
      {'start_minute': 1140, 'end_minute': 1170},
    ],
  },
);

void main() {
  late FakeAiApi api;

  setUp(() => api = FakeAiApi());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Locale locale = const Locale('en'),
    ThemeData? theme,
    double textScale = 1,
    Size size = const Size(400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = testContainer(
      overrides: [
        aiApiProvider.overrideWithValue(api),
        accountApiProvider.overrideWithValue(FakeAccountApi()),
        sessionStoreProvider.overrideWithValue(InMemorySessionStore()),
        restoredSessionProvider.overrideWithValue(null),
        workspaceSwitcherProvider.overrideWithValue(FakeWorkspaceSwitcher()),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme ?? AppTheme.light(),
          locale: locale,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('scenario A: edit time, duration and priority, then apply the new revision', (
    tester,
  ) async {
    final p = api.register(english());
    await pump(tester, AiRecommendationCard(proposal: p));
    expect(find.text('English practice'), findsOneWidget);
    expect(find.text('Why: You set a goal to improve your English.'), findsOneWidget);
    expect(find.text('• Goal: Improve English (active)'), findsOneWidget);
    expect(find.text('25 min'), findsOneWidget);

    await tap(tester, find.byKey(const Key('proposal-edit-p-eng')));
    await tap(tester, find.byKey(const Key('ai-editor-duration-45')));
    await tap(tester, find.text('High'));
    await tap(tester, find.byKey(const Key('ai-editor-save')));
    expect(api.calls, containsAllInOrder(['edit:p-eng', 'validate:p-eng']));
    expect(find.text('45 min'), findsOneWidget);
    expect(api.actions['p-eng']!['revision'], 2);

    await tap(tester, find.byKey(const Key('proposal-apply-p-eng')));
    expect(api.actions['p-eng']!['status'], 'executed');
    expect(find.text('Applied'), findsOneWidget);
    expect((api.actions['p-eng']!['payload'] as Map)['priority'], 'high');
  });

  testWidgets('scenario B: reschedule shows old and new side by side; undo asks first', (
    tester,
  ) async {
    final p = api.register(reschedule());
    await pump(tester, AiRecommendationCard(proposal: p));
    expect(find.text('Important report'), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);
    expect(find.text('Suggested'), findsOneWidget);
    expect(find.text('3:00 PM – 4:00 PM'), findsOneWidget);
    expect(find.text('9:00 AM – 10:00 AM'), findsOneWidget);

    await tap(tester, find.byKey(const Key('proposal-apply-p-move')));
    expect(api.calls.where((c) => c == 'confirm:p-move'), hasLength(1));
    await tap(tester, find.byKey(const Key('proposal-undo-p-move')));
    expect(find.text('Undo this change?'), findsOneWidget);
    await tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text('Undo')));
    expect(api.calls, contains('undo:p-move'));
    expect(find.text('Undone'), findsOneWidget);
  });

  testWidgets('a conflict explains itself and a free time can be chosen', (tester) async {
    final p = api.register(overlapping());
    await pump(tester, AiRecommendationCard(proposal: p));
    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.text('Overlaps with Gym. Nothing else will be moved.'), findsOneWidget);
    await tap(tester, find.byKey(const Key('proposal-slot-p-clash-1140')));
    final payload = api.actions['p-clash']!['payload'] as Map;
    expect((payload['start_minute'], payload['end_minute']), (1140, 1170));
    expect(find.text('Needs attention'), findsNothing);
    await tap(tester, find.byKey(const Key('proposal-apply-p-clash')));
    expect(api.actions['p-clash']!['status'], 'executed');
  });

  testWidgets('offline: nothing applied, said plainly; the retry reuses the same key', (
    tester,
  ) async {
    final p = api.register(english());
    await pump(tester, AiRecommendationCard(proposal: p));
    api.error = const ApiException(ApiFailureKind.network);
    await tap(tester, find.byKey(const Key('proposal-apply-p-eng')));
    expect(find.textContaining("Not applied: you're offline"), findsOneWidget);
    expect(api.actions['p-eng']!['status'], 'validated');
    api.error = null;
    await tap(tester, find.byKey(const Key('proposal-apply-p-eng')));
    expect(api.actions['p-eng']!['status'], 'executed');
    expect(api.confirmKeys, hasLength(2));
    expect(api.confirmKeys.toSet(), hasLength(1)); // same tap, same key
  });

  testWidgets('undo refuses to overwrite newer changes', (tester) async {
    final p = api.register(english());
    await pump(tester, AiRecommendationCard(proposal: p));
    await tap(tester, find.byKey(const Key('proposal-apply-p-eng')));
    api.undoConflict = true;
    await tap(tester, find.byKey(const Key('proposal-undo-p-eng')));
    expect(find.textContaining("can't be undone automatically"), findsOneWidget);
    expect(find.text('Applied'), findsOneWidget);
  });

  testWidgets('batch: only the selected ones, confirmed together, results per item', (
    tester,
  ) async {
    final a = api.register(english());
    final b = api.register(reschedule());
    final c = api.register(proposalJson('p-walk', payload: {'title': 'Walk'}));
    api.failInBatch.add('p-move');
    await pump(tester, AiActionSelection(proposals: [a, b, c]));
    expect(find.text('Apply selected'), findsOneWidget);
    await tap(tester, find.byKey(const Key('proposal-select-p-eng')));
    await tap(tester, find.byKey(const Key('proposal-select-p-move')));
    await tap(tester, find.byKey(const Key('ai-apply-selected')));
    // The dialog lists exactly what will change.
    expect(find.text('Apply these 2 changes?'), findsOneWidget);
    expect(find.text('• English practice\n• Important report'), findsOneWidget);
    await tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text('Apply')));
    expect(api.calls, contains('batch:p-eng,p-move'));
    expect(find.text('Applied: 1 · Not applied: 1'), findsOneWidget);
    expect(find.text('Important report · not applied'), findsOneWidget);
    expect(api.actions['p-walk']!['status'], 'validated'); // not selected, untouched
  });

  for (final (locale, overlap) in [
    (const Locale('uz'), 'Gym bilan ustma-ust tushadi. Boshqa hech narsa koʻchirilmaydi.'),
    (const Locale('ru'), 'Пересекается с: Gym. Ничего другого не будет перенесено.'),
  ]) {
    testWidgets('conflict card in ${locale.languageCode}', (tester) async {
      await pump(
        tester,
        AiRecommendationCard(proposal: api.register(overlapping())),
        locale: locale,
      );
      expect(find.text(overlap), findsOneWidget);
    });
  }

  testWidgets('dark mode, 2x text on a 320 dp phone: no overflow', (tester) async {
    await pump(
      tester,
      AiActionSelection(proposals: [api.register(reschedule()), api.register(overlapping())]),
      theme: AppTheme.dark(),
      textScale: 2,
      size: const Size(320, 900),
    );
    expect(tester.takeException(), isNull);
  });

  test('waiting suggestions are fetched again for the next account', () async {
    api.register(english());
    final account = FakeAccountApi();
    final c = testContainer(
      overrides: [
        aiApiProvider.overrideWithValue(api),
        ...aiOverrides(api, AiAvailability.ready).skip(1),
        accountApiProvider.overrideWithValue(account),
        sessionStoreProvider.overrideWithValue(InMemorySessionStore()),
        restoredSessionProvider.overrideWithValue(null),
        workspaceSwitcherProvider.overrideWithValue(FakeWorkspaceSwitcher()),
      ],
    );
    final sub = c.listen(aiPendingActionsProvider, (_, _) {});
    addTearDown(sub.close);
    await c.read(accountControllerProvider.notifier).signIn(testEmail, testPassword);
    expect((await c.read(aiPendingActionsProvider.future)).single.id, 'p-eng');
    final before = api.calls.where((x) => x == 'pendingActions').length;
    await c.read(accountControllerProvider.notifier).signOut();
    await c.read(aiPendingActionsProvider.future);
    expect(api.calls.where((x) => x == 'pendingActions').length, before + 1);
  });
}
