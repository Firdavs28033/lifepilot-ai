import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/browser_auth.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/features/account/application/account_controller.dart';
import 'package:lifepilot/features/account/domain/account.dart';
import 'package:lifepilot/features/sync/application/sync_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_account.dart';
import '../../helpers/fake_sync_server.dart';
import '../../helpers/test_app.dart';

/// Telegram sign-in on the device (Prompt 006.2). The browser and backend are fakes: this
/// does not verify real Telegram sign-in.
class _Harness {
  _Harness({StoredSession? restored, bool guestHasData = false, Map<String, Object>? prefs})
    : api = FakeAccountApi(),
      browser = FakeBrowserAuth(),
      store = InMemorySessionStore(restored),
      workspaces = FakeWorkspaceSwitcher(hasData: guestHasData) {
    container = ProviderContainer(
      overrides: [
        accountApiProvider.overrideWithValue(api),
        browserAuthProvider.overrideWithValue(browser),
        sessionStoreProvider.overrideWithValue(store),
        restoredSessionProvider.overrideWithValue(restored),
        preferencesStoreProvider.overrideWithValue(InMemoryPreferencesStore(prefs)),
        workspaceSwitcherProvider.overrideWithValue(workspaces),
      ],
    );
    addTearDown(container.dispose);
  }

  final FakeAccountApi api;
  final FakeBrowserAuth browser;
  final InMemorySessionStore store;
  final FakeWorkspaceSwitcher workspaces;
  late final ProviderContainer container;

  AccountController get controller => container.read(accountControllerProvider.notifier);
  AccountState get state => container.read(accountControllerProvider);
  WorkspaceRegistry get registry => container.read(workspaceRegistryProvider);
}

Matcher _failure(BrowserAuthFailure f) =>
    isA<BrowserAuthException>().having((e) => e.failure, 'failure', f);

void main() {
  group('PKCE', () {
    test('S256 matches the RFC 7636 example', () {
      expect(
        PkcePair.s256('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('verifiers are random, unpadded base64url of 43 characters', () {
      final a = PkcePair.generate(), b = PkcePair.generate();
      expect(a.verifier, hasLength(43));
      expect(a.verifier, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
      expect(a.challenge, hasLength(43));
      expect(a.verifier, isNot(b.verifier));
    });
  });

  group('controller', () {
    test('sign in: only the challenge leaves the device before the browser step', () async {
      final h = _Harness();
      h.api.telegramUser = telegramUser();
      await h.controller.signInWithTelegram();
      expect(h.api.calls, ['telegramStart', 'telegramComplete:txn-1:handoff-1']);
      expect(PkcePair.s256(h.api.telegramVerifier!), h.api.telegramChallenge);
      expect(h.browser.opened.single.host, 'oauth.telegram.test');
      expect(h.state.isSignedIn, isTrue);
      expect(h.state.user!.email, isNull);
      // Email-less identity survives a restart; tokens only in secure storage.
      final restored = StoredSession.decode(h.store.session!.encode())!;
      expect(restored.identity.email, isNull);
      expect(restored.identity.userId, 'tg-user-1');
      expect(h.store.session!.encode(), isNot(contains('access-')));
    });

    test('cancelled in the browser: stays a guest, nothing completed', () async {
      final h = _Harness();
      h.browser.cancel = true;
      await expectLater(
        h.controller.signInWithTelegram(),
        throwsA(_failure(BrowserAuthFailure.cancelled)),
      );
      expect(h.state.isSignedIn, isFalse);
      expect(h.api.calls, ['telegramStart']);
      expect(h.store.session, isNull);
    });

    test('redirect outcomes map to failures; foreign transactions are refused', () async {
      final h = _Harness();
      final cases = {
        'status=cancelled&transaction_id=txn-1': BrowserAuthFailure.cancelled,
        'status=expired': BrowserAuthFailure.expired,
        'status=unavailable&transaction_id=txn-1': BrowserAuthFailure.unavailable,
        'status=failed&transaction_id=txn-1': BrowserAuthFailure.failed,
        // A handoff for another attempt (e.g. injected by another app) is not used.
        'status=ok&transaction_id=other&handoff=h': BrowserAuthFailure.failed,
        'status=ok&transaction_id=txn-1': BrowserAuthFailure.failed,
      };
      for (final MapEntry(key: query, value: failure) in cases.entries) {
        h.browser.redirect = Uri.parse('lifepilot://auth/telegram?$query');
        await expectLater(h.controller.signInWithTelegram(), throwsA(_failure(failure)));
      }
      expect(h.api.calls.where((c) => c.startsWith('telegramComplete')), isEmpty);
      expect(h.state.isSignedIn, isFalse);
    });

    test('provider not configured surfaces the server error; no browser opened', () async {
      final h = _Harness();
      h.api.telegramError = apiError(503, 'provider_not_configured');
      await expectLater(h.controller.signInWithTelegram(), throwsA(isA<Object>()));
      expect(h.browser.opened, isEmpty);
    });

    test('guest data is preserved: first Telegram sign-in asks, uploads nothing', () async {
      final h = _Harness(guestHasData: true);
      h.api.telegramUser = telegramUser();
      await h.controller.signInWithTelegram();
      expect(h.state.workspaceChoicePending, isTrue);
      expect(h.workspaces.activations, isEmpty); // still on the guest file, untouched
      expect(h.registry.guestFile, WorkspaceRegistry.defaultGuestFile);
      await h.controller.chooseWorkspace();
      final file = h.registry.accountFile('tg-user-1')!;
      expect(h.workspaces.activeFile, file);
      expect(h.workspaces.owners[file], 'tg-user-1');
    });

    test('account switching: Telegram sign-in as another user never opens the first '
        "user's workspace", () async {
      final h = _Harness(
        restored: const StoredSession(
          refreshToken: 'lprt_stored',
          identity: CachedIdentity(userId: 'user-1', email: testEmail, emailVerified: true),
        ),
        prefs: {'workspace.account.user-1': 'lifepilot_acct_one'},
      );
      h.api.telegramUser = telegramUser(id: 'tg-user-2');
      await h.controller.signInWithTelegram();
      expect(h.state.user!.id, 'tg-user-2');
      expect(h.store.session!.identity.userId, 'tg-user-2');
      expect(h.workspaces.activeFile, isNot('lifepilot_acct_one'));
      expect(h.workspaces.owners['lifepilot_acct_one'], isNull);
      expect(h.registry.accountFile('tg-user-2'), isNot('lifepilot_acct_one'));
      expect(h.controller.accessTokenFor('user-1'), isNull);
    });

    test('link sends the password and records the provider; unlink removes it', () async {
      final h = _Harness();
      await h.controller.signIn(testEmail, testPassword);
      await h.controller.linkTelegram(password: testPassword);
      expect(h.api.linkPassword, testPassword);
      expect(PkcePair.s256(h.api.telegramVerifier!), h.api.telegramChallenge);
      expect(h.state.user!.isLinked('telegram'), isTrue);
      await h.controller.unlinkProvider('telegram', password: testPassword);
      expect(h.state.user!.isLinked('telegram'), isFalse);
    });

    test('add an email later: pending until the code is confirmed', () async {
      final h = _Harness();
      h.api.telegramUser = telegramUser();
      await h.controller.signInWithTelegram();
      h.api.user = h.state.user!;
      await h.controller.addEmail(' tg@example.com ');
      expect(h.state.user!.email, isNull);
      expect(h.state.user!.pendingEmail, 'tg@example.com');
      await h.controller.confirmEmail('ABCD1234');
      expect(h.state.user!.email, 'tg@example.com');
      expect(h.state.user!.emailVerified, isTrue);
    });

    test('sign-in method count protects the last method', () {
      expect(telegramUser().signInMethodCount, 1);
      const both = AccountUser(
        id: 'u',
        email: testEmail,
        emailVerified: true,
        linkedProviders: ['telegram'],
      );
      expect(both.signInMethodCount, 2);
    });
  });

  group('screens', () {
    late FakeAccountApi api;
    late FakeBrowserAuth browser;
    late InMemorySessionStore store;
    late TestWorkspaceFiles files;

    setUp(() {
      api = FakeAccountApi();
      browser = FakeBrowserAuth();
      store = InMemorySessionStore();
      files = TestWorkspaceFiles();
    });

    Future<void> pump(WidgetTester tester) => pumpLifeApp(
      tester,
      db: files.open('lifepilot'),
      overrides: [
        accountApiProvider.overrideWithValue(api),
        browserAuthProvider.overrideWithValue(browser),
        sessionStoreProvider.overrideWithValue(store),
        databaseOpenerProvider.overrideWithValue(files.open),
        workspaceFileDeleterProvider.overrideWithValue(files.delete),
        syncApiProvider.overrideWithValue(FakeSyncApi(FakeSyncServer())),
      ],
    );

    Future<void> openWelcome(WidgetTester tester) async {
      await tapTab(tester, 'Profile');
      final open = find.byKey(const Key('account-open'));
      await tester.scrollUntilVisible(
        open,
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
    }

    testWidgets('not configured: no working Telegram button, honest "not available"', (
      tester,
    ) async {
      await pump(tester);
      await openWelcome(tester);
      expect(find.byKey(const Key('account-telegram')), findsNothing);
      await tester.tap(find.byKey(const Key('account-telegram-unavailable')));
      await tester.pumpAndSettle();
      expect(find.textContaining('not configured'), findsOneWidget);
      expect(api.calls, isEmpty);
      expect(browser.opened, isEmpty);
    });

    testWidgets('configured: Continue with Telegram signs in with an email-less account', (
      tester,
    ) async {
      api.telegramAvailable = true;
      api.telegramUser = telegramUser();
      await pump(tester);
      await openWelcome(tester);
      expect(find.text('Continue with Telegram'), findsOneWidget);
      await tester.tap(find.byKey(const Key('account-telegram')));
      await tester.pumpAndSettle();
      expect(store.session!.identity.userId, 'tg-user-1');
      expect(find.text('Telegram User'), findsOneWidget); // no email shown or invented
      expect(find.byKey(const Key('account-add-email')), findsOneWidget);
      expect(find.text('Not verified'), findsNothing);
    });

    testWidgets('cancelled Telegram sign-in shows a message and stays a guest', (tester) async {
      api.telegramAvailable = true;
      browser.cancel = true;
      await pump(tester);
      await openWelcome(tester);
      await tester.tap(find.byKey(const Key('account-telegram')));
      await tester.pumpAndSettle();
      expect(find.text('Telegram sign-in was cancelled.'), findsOneWidget);
      expect(store.session, isNull);
    });

    for (final (locale, label) in [
      ('uz', 'Telegram orqali kirish'),
      ('ru', 'Войти через Telegram'),
    ]) {
      testWidgets('button label in $locale', (tester) async {
        api.telegramAvailable = true;
        await pumpLifeApp(
          tester,
          db: files.open('lifepilot'),
          deviceLocale: Locale(locale),
          overrides: [
            accountApiProvider.overrideWithValue(api),
            browserAuthProvider.overrideWithValue(browser),
            sessionStoreProvider.overrideWithValue(store),
            databaseOpenerProvider.overrideWithValue(files.open),
            workspaceFileDeleterProvider.overrideWithValue(files.delete),
            syncApiProvider.overrideWithValue(FakeSyncApi(FakeSyncServer())),
          ],
        );
        await tester.tap(find.byType(NavigationDestination).last);
        await tester.pumpAndSettle();
        final open = find.byKey(const Key('account-open'));
        await tester.scrollUntilVisible(
          open,
          200,
          scrollable: find.byType(Scrollable).hitTestable().first,
        );
        await tester.pumpAndSettle();
        await tester.tap(open);
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
      });
    }

    Future<void> openConnected(WidgetTester tester) async {
      await tapTab(tester, 'Profile');
      final tile = find.byKey(const Key('account-connected'));
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    Future<void> signInWithTelegram(WidgetTester tester) async {
      api.telegramAvailable = true;
      api.telegramUser = telegramUser();
      api.user = telegramUser();
      await pump(tester);
      await openWelcome(tester);
      await tester.tap(find.byKey(const Key('account-telegram')));
      await tester.pumpAndSettle();
    }

    Future<void> signInWithEmail(WidgetTester tester, {bool telegram = true}) async {
      api.telegramAvailable = telegram;
      api.user = testUser(verified: true);
      await pump(tester);
      await openWelcome(tester);
      await tester.tap(find.byKey(const Key('account-sign-in')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sign-in-email')), testEmail);
      await tester.enterText(find.byKey(const Key('sign-in-password')), testPassword);
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
    }

    testWidgets('telegram-only: the last method cannot be disconnected', (tester) async {
      await signInWithTelegram(tester);
      await openConnected(tester);
      final disconnect = tester.widget<TextButton>(
        find.byKey(const Key('connected-telegram-disconnect')),
      );
      expect(disconnect.onPressed, isNull);
      expect(find.byKey(const Key('connected-last-method')), findsOneWidget);
      expect(find.byKey(const Key('connected-email-add')), findsOneWidget);
      // Google/Apple are not offered as working.
      expect(find.byKey(const Key('connected-google-connect')), findsNothing);
    });

    testWidgets('add an email from the account: code confirms it', (tester) async {
      await signInWithTelegram(tester);
      final add = find.byKey(const Key('account-add-email'));
      await tester.scrollUntilVisible(
        add,
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('add-email-address')), 'tg@example.com');
      await tester.tap(find.byKey(const Key('add-email-send')));
      await tester.pumpAndSettle();
      expect(find.textContaining('tg@example.com'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('add-email-code')), 'ABCD1234');
      await tester.tap(find.byKey(const Key('add-email-confirm')));
      await tester.pumpAndSettle();
      expect(api.calls, contains('confirmEmail:ABCD1234'));
      expect(find.text('tg@example.com'), findsOneWidget);
    });

    testWidgets('connect asks for confirmation and the password, then links', (tester) async {
      await signInWithEmail(tester);
      await openConnected(tester);
      await tester.tap(find.byKey(const Key('connected-telegram-connect')));
      await tester.pumpAndSettle();
      expect(find.text('Connect Telegram?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('connected-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Enter your password'), findsOneWidget); // required, nothing sent
      expect(api.calls, isNot(contains('telegramLinkStart')));
      await tester.enterText(find.byKey(const Key('connected-password')), testPassword);
      await tester.tap(find.byKey(const Key('connected-confirm')));
      await tester.pumpAndSettle();
      expect(api.linkPassword, testPassword);
      expect(find.byKey(const Key('connected-telegram-disconnect')), findsOneWidget);
    });

    testWidgets('link conflict is explained, nothing merged', (tester) async {
      await signInWithEmail(tester);
      api.linkError = apiError(409, 'identity_in_use');
      await openConnected(tester);
      await tester.tap(find.byKey(const Key('connected-telegram-connect')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('connected-password')), testPassword);
      await tester.tap(find.byKey(const Key('connected-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('This Telegram account is already connected to another LifePilot account.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('connected-telegram-connect')), findsOneWidget);
    });

    testWidgets('provider unavailable: Telegram shown as not available', (tester) async {
      await signInWithEmail(tester, telegram: false);
      await openConnected(tester);
      expect(find.byKey(const Key('connected-telegram-connect')), findsNothing);
      expect(find.text('Not available yet'), findsWidgets);
    });
  });
}
