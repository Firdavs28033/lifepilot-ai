// Phase 06 (Life Intelligence) on mobile: consent, chat lifecycle, proposals, memory,
// reviews, account binding, localization and large text. The AI API is a scripted fake:
// no network, no AI provider, and no reply is ever invented by the app.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/core/sync/sync_store.dart';
import 'package:lifepilot/features/account/application/account_controller.dart';
import 'package:lifepilot/features/ai/ai.dart';
import 'package:lifepilot/features/coach/application/coach_controller.dart';
import 'package:lifepilot/features/planner/data/task_repository.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';
import 'package:lifepilot/features/sync/application/sync_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_account.dart';
import '../../helpers/fake_ai.dart';
import '../../helpers/fake_sync_server.dart';
import '../../helpers/test_app.dart';

const _acct = 'accounts/lifepilot_acct_test';

void main() {
  late FakeAiApi ai;
  late FakeAccountApi account;
  late TestWorkspaceFiles files;
  late FakeSyncServer server;

  setUp(() {
    ai = FakeAiApi();
    account = FakeAccountApi();
    files = TestWorkspaceFiles();
    server = FakeSyncServer();
  });

  Future<void> pumpSignedIn(
    WidgetTester tester, {
    AiAvailability availability = AiAvailability.ready,
    Future<void> Function(AppDatabase db)? seed,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    final db = files.open(_acct);
    const session = StoredSession(
      refreshToken: 'lprt_x',
      identity: CachedIdentity(userId: 'user-1', email: testEmail, emailVerified: true),
    );
    await pumpLifeApp(
      tester,
      db: db,
      deviceLocale: locale,
      textScale: textScale,
      seed: (db) async {
        await SyncStore(db).bindOwner('user-1');
        await seed?.call(db);
      },
      prefs: {'workspace.account.user-1': _acct},
      workspaceFile: _acct,
      overrides: [
        accountApiProvider.overrideWithValue(account),
        sessionStoreProvider.overrideWithValue(InMemorySessionStore(session)),
        restoredSessionProvider.overrideWithValue(session),
        databaseOpenerProvider.overrideWithValue(files.open),
        syncApiProvider.overrideWithValue(FakeSyncApi(server)),
        ...aiOverrides(ai, availability),
      ],
    );
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('coach controller', () {
    test('sends trimmed text with the language and keeps the conversation', () async {
      final c = testContainer(overrides: [aiApiProvider.overrideWithValue(ai)]);
      final ctl = c.read(coachControllerProvider.notifier);
      ai.replies.add(() => FakeAiApi.reply('First answer', proposals: [proposalJson('p1')]));
      ai.replies.add(() => FakeAiApi.reply('Second answer', id: 'm2'));

      await ctl.send('   ', language: 'en');
      expect(ai.chatRequests, isEmpty);

      await ctl.send('  Help me plan my day.  ', language: 'uz');
      await ctl.send('And tomorrow?', language: 'uz');
      final state = c.read(coachControllerProvider);
      expect(ai.chatRequests.first, {
        'message': 'Help me plan my day.',
        'language': 'uz',
        'conversation_id': null,
      });
      expect(ai.chatRequests.last['conversation_id'], 'c1');
      expect(
        [for (final m in state.messages) m.text],
        ['Help me plan my day.', 'First answer', 'And tomorrow?', 'Second answer'],
      );
      expect(state.proposals['m-reply']!.single.id, 'p1');
      expect(state.sending, isFalse);
    });

    test('a failure keeps the unsent text and names the reason; nothing is invented', () async {
      final c = testContainer(overrides: [aiApiProvider.overrideWithValue(ai)]);
      final ctl = c.read(coachControllerProvider.notifier);
      ai.error = const ApiException(
        ApiFailureKind.client,
        statusCode: 429,
        code: 'ai_quota_exceeded',
      );
      await ctl.send('Plan my week', language: 'en');
      var state = c.read(coachControllerProvider);
      expect(state.messages, isEmpty);
      expect(state.error, AiErrorKind.quota);
      expect(state.unsent, 'Plan my week');

      ai.error = null;
      ai.replies.add(() => FakeAiApi.reply('Here is a plan.'));
      await ctl.send(state.unsent!, language: 'en');
      state = c.read(coachControllerProvider);
      expect(state.error, isNull);
      expect(state.messages.last.text, 'Here is a plan.');
    });

    test('stop ignores a reply that arrives later', () async {
      final c = testContainer(overrides: [aiApiProvider.overrideWithValue(ai)]);
      final ctl = c.read(coachControllerProvider.notifier);
      final pending = Completer<AiChatReply>();
      ai.replies.add(() => pending.future);
      final sending = ctl.send('Slow question', language: 'en');
      await Future<void>.delayed(Duration.zero);
      expect(c.read(coachControllerProvider).sending, isTrue);

      ctl.stop();
      pending.complete(FakeAiApi.reply('Too late'));
      await sending;
      final state = c.read(coachControllerProvider);
      expect(state.sending, isFalse);
      expect(state.messages, isEmpty);
      expect(state.unsent, 'Slow question');
    });

    test('signing out discards the conversation and a late reply', () async {
      final c = testContainer(
        overrides: [
          aiApiProvider.overrideWithValue(ai),
          accountApiProvider.overrideWithValue(account),
          sessionStoreProvider.overrideWithValue(InMemorySessionStore()),
          restoredSessionProvider.overrideWithValue(null),
          workspaceSwitcherProvider.overrideWithValue(FakeWorkspaceSwitcher()),
        ],
      );
      await c.read(accountControllerProvider.notifier).signIn(testEmail, testPassword);
      expect(c.read(accountControllerProvider).user?.id, 'user-1');
      final pending = Completer<AiChatReply>();
      ai.replies.add(() => pending.future);
      final sending = c.read(coachControllerProvider.notifier).send('Private', language: 'en');
      await Future<void>.delayed(Duration.zero);
      expect(c.read(coachControllerProvider).messages, isNotEmpty);

      await c.read(accountControllerProvider.notifier).signOut();
      pending.complete(FakeAiApi.reply('Answer for the old account'));
      await sending;
      final state = c.read(coachControllerProvider);
      expect(state.messages, isEmpty);
      expect(state.conversationId, isNull);
    });

    test('error codes map to what the user can do', () {
      ApiException e(String code) =>
          ApiException(ApiFailureKind.client, statusCode: 400, code: code);
      expect(aiErrorKind(const ApiException(ApiFailureKind.network)), AiErrorKind.offline);
      expect(aiErrorKind(e('ai_consent_required')), AiErrorKind.consent);
      expect(aiErrorKind(e('ai_category_required')), AiErrorKind.consent);
      expect(aiErrorKind(e('ai_budget_exhausted')), AiErrorKind.unavailable);
      expect(aiErrorKind(e('ai_busy')), AiErrorKind.busy);
      expect(aiErrorKind(e('ai_timeout')), AiErrorKind.failed);
      expect(aiErrorKind(StateError('x')), AiErrorKind.failed);
    });

    test('a suggestion is titled in plain words, never raw JSON', () {
      final p = AiProposal.fromJson(proposalJson('p1'));
      expect(recommendationTitle(p), 'Focus block');
      expect(p.ready, isTrue);
    });
  });

  group('coach screen', () {
    testWidgets('consent: memory is off by default and nothing is sent before opting in', (
      tester,
    ) async {
      ai.prefs = preferencesJson(enabled: false, consentVersion: null);
      await pumpSignedIn(tester, availability: AiAvailability.needsConsent);
      await tapTab(tester, 'AI Coach');
      expect(find.byKey(const Key('ai-unavailable-needsConsent')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('coach-input'))).enabled, isFalse);

      await tapVisible(tester, find.byKey(const Key('ai-unavailable-action')));
      expect(find.text('Turn on the AI coach'), findsWidgets);
      await tester.scrollUntilVisible(
        find.byKey(const Key('ai-category-memory')),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      expect(
        tester.widget<SwitchListTile>(find.byKey(const Key('ai-category-memory'))).value,
        isFalse,
      );
      expect(ai.calls.where((c) => c == 'chat'), isEmpty);

      await tapVisible(tester, find.byKey(const Key('ai-consent-accept')));
      final update = ai.preferenceUpdates.single;
      expect(update['accept_consent_version'], aiConsentVersion);
      expect(update['ai_enabled'], isTrue);
      expect(update['memory_enabled'], isFalse);
      expect(update['permitted_categories'], isNot(contains('memory')));
      // Back on the coach, now usable.
      expect(tester.widget<TextField>(find.byKey(const Key('coach-input'))).enabled, isTrue);
    });

    testWidgets('chat shows the reply, an AI label and a proposal that needs Apply', (
      tester,
    ) async {
      ai.replies.add(
        () => FakeAiApi.reply('Start with the report.', proposals: [proposalJson('p1')]),
      );
      await pumpSignedIn(tester);
      await tapTab(tester, 'AI Coach');
      await tester.tap(find.widgetWithText(ActionChip, 'Help me plan my day.'));
      await tester.pumpAndSettle();

      expect(find.text('Help me plan my day.'), findsOneWidget);
      expect(find.text('Start with the report.'), findsOneWidget);
      expect(find.textContaining('AI-generated'), findsOneWidget);
      expect(find.byKey(const Key('proposal-p1')), findsOneWidget);
      expect(ai.calls, isNot(contains('confirm:p1'))); // nothing applied on its own

      await tapVisible(tester, find.byKey(const Key('proposal-apply-p1')));
      expect(ai.calls, contains('confirm:p1'));
      expect(find.text('Applied'), findsOneWidget);
      expect(find.byKey(const Key('proposal-apply-p1')), findsNothing);
    });

    testWidgets('a failed message can be retried; stop ignores a late reply', (tester) async {
      await pumpSignedIn(tester);
      await tapTab(tester, 'AI Coach');
      await tester.enterText(find.byKey(const Key('coach-input')), 'Plan my week');
      await tester.tap(find.byKey(const Key('coach-send')));
      await tester.pumpAndSettle();
      expect(find.text("AI isn't available on the server right now."), findsOneWidget);

      ai.replies.add(() => FakeAiApi.reply('Your week plan.'));
      await tapVisible(tester, find.byKey(const Key('coach-retry')));
      expect(find.text('Your week plan.'), findsOneWidget);
      expect(find.byKey(const Key('coach-error')), findsNothing);

      final pending = Completer<AiChatReply>();
      ai.replies.add(() => pending.future);
      await tester.enterText(find.byKey(const Key('coach-input')), 'Slow one');
      await tester.tap(find.byKey(const Key('coach-send')));
      await tester.pump();
      expect(find.byKey(const Key('coach-stop')), findsOneWidget);
      await tester.tap(find.byKey(const Key('coach-stop')));
      await tester.pump();
      pending.complete(FakeAiApi.reply('Too late', id: 'm-late'));
      await tester.pumpAndSettle();
      expect(find.text('Too late'), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('coach-input'))).enabled, isTrue);
    });

    testWidgets('an expired suggestion is marked expired, not as an AI failure', (tester) async {
      ai.replies.add(() => FakeAiApi.reply('Try this.', proposals: [proposalJson('p-old')]));
      await pumpSignedIn(tester);
      await tapTab(tester, 'AI Coach');
      await tester.enterText(find.byKey(const Key('coach-input')), 'Plan');
      await tester.tap(find.byKey(const Key('coach-send')));
      await tester.pumpAndSettle();
      ai.error = const ApiException(
        ApiFailureKind.client,
        statusCode: 409,
        code: 'proposal_expired',
      );
      await tapVisible(tester, find.byKey(const Key('proposal-apply-p-old')));
      expect(find.text('Expired'), findsOneWidget);
      expect(find.byKey(const Key('proposal-apply-p-old')), findsNothing);
      expect(find.textContaining("couldn't answer"), findsNothing);
    });

    testWidgets('history opens an earlier conversation', (tester) async {
      await pumpSignedIn(tester);
      await tapTab(tester, 'AI Coach');
      await tester.tap(find.byKey(const Key('coach-history')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Planning my week'));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('messages:c-old'));
      expect(find.text('Earlier answer'), findsOneWidget);
    });

    testWidgets('a crisis safety reply is labelled as not AI-generated', (tester) async {
      ai.replies.add(
        () => FakeAiApi.reply('Please contact local emergency services.', safety: true),
      );
      await pumpSignedIn(tester);
      await tapTab(tester, 'AI Coach');
      await tester.enterText(find.byKey(const Key('coach-input')), 'I need help');
      await tester.tap(find.byKey(const Key('coach-send')));
      await tester.pumpAndSettle();
      expect(find.text('Safety information, not AI-generated'), findsOneWidget);
      expect(find.textContaining('AI-generated. It can be wrong'), findsNothing);
    });
  });

  group('settings and memory', () {
    testWidgets('memories can be deleted; usage is shown', (tester) async {
      ai.prefs = preferencesJson(memory: true, categories: ['tasks', 'memory']);
      ai.memoryList = [
        AiMemory.fromJson({
          'id': 'mem1',
          'memory_type': 'preference',
          'content': 'Prefers mornings for deep work',
          'source': 'user',
        }),
      ];
      await pumpSignedIn(tester);
      await tapTab(tester, 'Profile');
      await tapVisible(tester, find.byKey(const Key('profile-ai')));
      expect(find.text('Prefers mornings for deep work'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('ai-usage')),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      expect(find.text('Today: 3 of 40 requests. This month: 12 of 600.'), findsOneWidget);

      await tapVisible(tester, find.byKey(const Key('memory-delete-mem1')));
      expect(ai.calls, contains('deleteMemory:mem1'));
      expect(find.text('Prefers mornings for deep work'), findsNothing);
      expect(find.text('Nothing saved yet.'), findsOneWidget);
    });

    testWidgets('turning AI off is one tap away', (tester) async {
      await pumpSignedIn(tester);
      await tapTab(tester, 'Profile');
      await tapVisible(tester, find.byKey(const Key('profile-ai')));
      await tapVisible(tester, find.byKey(const Key('ai-turn-off')));
      expect(ai.preferenceUpdates.last, {'ai_enabled': false});
      expect(find.byKey(const Key('ai-unavailable-needsConsent')), findsOneWidget);
    });
  });

  group('reviews and briefing', () {
    Future<void> seedTask(AppDatabase db) =>
        DriftTaskRepository(db)
            .upsert(PlannerTask(id: 't1', title: 'Write report', start: DateTime(2026, 11, 21, 9)));

    testWidgets('a weekly review shows computed facts and the AI text, labelled', (tester) async {
      await pumpSignedIn(tester, seed: seedTask);
      await tapTab(tester, 'Insights');
      await tapVisible(tester, find.byKey(const Key('ai-review-weekly')));
      expect(ai.generatedReviews, ['weekly']);
      expect(find.text('Weekly review'), findsWidgets);
      expect(find.text('A steady day: two of three tasks done.'), findsOneWidget);
      expect(find.text('• Tasks: 2 of 3 done'), findsOneWidget);
      expect(find.textContaining('AI-generated'), findsOneWidget);
    });

    testWidgets('without AI text the review says it is facts only', (tester) async {
      ai.reviewResponse = (type) => reviewJson(type: type, generated: false);
      await pumpSignedIn(tester, seed: seedTask, availability: AiAvailability.needsConsent);
      await tapTab(tester, 'Insights');
      await tester.scrollUntilVisible(
        find.text('Without the AI coach, reviews show the calculated facts only.'),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tapVisible(tester, find.byKey(const Key('ai-review-daily')));
      expect(find.text('Calculated facts only. No AI text was generated.'), findsOneWidget);
      expect(find.textContaining('AI-generated'), findsNothing);
    });

    testWidgets('the morning briefing loads only when asked', (tester) async {
      await pumpSignedIn(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('ai-briefing')), 300);
      expect(ai.generatedReviews, isEmpty);
      await tapVisible(tester, find.byKey(const Key('ai-briefing-load')));
      expect(ai.generatedReviews, ['morning']);
      expect(find.text('• Call the bank before noon'), findsOneWidget);
    });

    testWidgets('a facts-only briefing says so and an empty day reads "none planned"', (
      tester,
    ) async {
      // Device finding (Phase 06): the card showed "Tasks: 0 of 0 done" without saying that
      // no AI text was generated.
      ai.reviewResponse = (type) {
        final r = reviewJson(type: type, generated: false);
        (r['analytics_snapshot'] as Map)['tasks'] = {'planned': 0, 'completed': 0};
        return r;
      };
      await pumpSignedIn(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('ai-briefing')), 300);
      await tapVisible(tester, find.byKey(const Key('ai-briefing-load')));
      expect(find.textContaining('Tasks: none planned'), findsOneWidget);
      expect(find.text('Calculated facts only. No AI text was generated.'), findsOneWidget);
      expect(find.textContaining('0 of 0'), findsNothing);
    });

    testWidgets('Today lists waiting suggestions and opens them for review', (tester) async {
      ai.register(proposalJson('p-wait', summary: 'Plan a walk', payload: {'title': 'Walk'}));
      await pumpSignedIn(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('ai-pending')), 300);
      expect(find.text('1 suggestion from your AI coach'), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('ai-pending-open')));
      expect(find.byKey(const Key('proposal-p-wait')), findsOneWidget);
      expect(ai.calls, isNot(contains('confirm:p-wait'))); // reviewing changes nothing
    });

    testWidgets('guests see that reviews need an account', (tester) async {
      await pumpLifeApp(tester, seed: seedTask);
      await tapTab(tester, 'Insights');
      await tester.scrollUntilVisible(find.byKey(const Key('ai-reviews-signed-out')), 300);
      expect(find.byKey(const Key('ai-review-daily')), findsNothing);
    });
  });

  group('localization and layout', () {
    for (final (locale, tab, text) in [
      (
        const Locale('uz'),
        'Murabbiy',
        'AI murabbiy oʻchirilgan. Uni yoqing va nimadan foydalanishi mumkinligini tanlang.',
      ),
      (
        const Locale('ru'),
        'AI-коуч',
        'AI-коуч выключен. Включите его и выберите, какие данные он может использовать.',
      ),
    ]) {
      testWidgets('consent notice in ${locale.languageCode}', (tester) async {
        await pumpSignedIn(tester, availability: AiAvailability.needsConsent, locale: locale);
        await tapTab(tester, tab);
        expect(find.text(text), findsOneWidget);
      });
    }

    testWidgets('consent screen fits at 2x text size', (tester) async {
      await pumpSignedIn(tester, availability: AiAvailability.needsConsent, textScale: 2);
      await tapTab(tester, 'AI Coach');
      await tapVisible(tester, find.byKey(const Key('ai-unavailable-action')));
      await tester.scrollUntilVisible(find.byKey(const Key('ai-consent-accept')), 300);
      expect(tester.takeException(), isNull);
    });
  });
}
