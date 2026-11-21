import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/features/sync/application/sync_controller.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/features/account/application/account_controller.dart';
import 'package:lifepilot/features/planner/data/task_repository.dart';
import 'package:lifepilot/features/planner/domain/planner_task.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_account.dart';
import '../../helpers/fake_sync_server.dart';
import '../../helpers/test_app.dart';

Future<void> _seedGuestTask(AppDatabase db) =>
    DriftTaskRepository(db)
        .upsert(PlannerTask(id: 'guest-1', title: 'Guest task', start: DateTime(2026, 11, 21, 10)));

/// Scrolls the visible list (lazy: off-screen items are not built) until [finder]
/// shows, then taps it.
Future<void> _scrollTo(WidgetTester tester, Finder finder, {bool up = false}) async {
  await tester.scrollUntilVisible(
    finder,
    up ? -200 : 200,
    scrollable: find.byType(Scrollable).hitTestable().first,
  );
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await _scrollTo(tester, finder);
  // Scrolling stops as soon as the item peeks in; bring it fully into view.
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openAccount(WidgetTester tester) async {
  await tapTab(tester, 'Profile');
  await _tapVisible(tester, find.byKey(const Key('account-open')));
}

Future<void> _signOut(WidgetTester tester) =>
    _tapVisible(tester, find.byKey(const Key('account-sign-out')));

Future<void> _signIn(WidgetTester tester, {String password = testPassword}) async {
  await tester.tap(find.byKey(const Key('account-sign-in')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('sign-in-email')), testEmail);
  await tester.enterText(find.byKey(const Key('sign-in-password')), password);
  await tester.tap(find.byKey(const Key('sign-in-submit')));
  await tester.pumpAndSettle();
}

void main() {
  late FakeAccountApi api;
  late InMemorySessionStore store;
  late TestWorkspaceFiles files;

  setUp(() {
    api = FakeAccountApi();
    store = InMemorySessionStore();
    files = TestWorkspaceFiles();
  });

  Future<InMemoryPreferencesStore> pump(WidgetTester tester, {bool guestTask = false}) =>
      pumpLifeApp(
        tester,
        db: files.open('lifepilot'),
        seed: guestTask ? _seedGuestTask : null,
        overrides: [
          accountApiProvider.overrideWithValue(api),
          sessionStoreProvider.overrideWithValue(store),
          databaseOpenerProvider.overrideWithValue(files.open),
          workspaceFileDeleterProvider.overrideWithValue(files.delete),
          syncApiProvider.overrideWithValue(FakeSyncApi(FakeSyncServer())),
        ],
      );

  testWidgets('guest mode: profile invites to sign in; providers are honestly unavailable', (
    tester,
  ) async {
    await pump(tester);
    await tapTab(tester, 'Profile');
    expect(find.byKey(const Key('account-guest-card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('account-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-google')));
    await tester.pumpAndSettle();
    expect(find.textContaining('not yet configured'), findsOneWidget);
    expect(api.calls, isEmpty); // nothing simulated, no network
  });

  testWidgets('sign-in form validates locally and shows server errors safely', (tester) async {
    await pump(tester);
    await _openAccount(tester);
    await tester.tap(find.byKey(const Key('account-sign-in')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sign-in-email')), 'not-an-email');
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(api.calls, isEmpty);

    api.loginError = apiError(401, 'invalid_credentials');
    await tester.enterText(find.byKey(const Key('sign-in-email')), testEmail);
    await tester.enterText(find.byKey(const Key('sign-in-password')), 'wrong passphrase');
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Email or password is incorrect.'), findsOneWidget);
    expect(store.session, isNull);
  });

  testWidgets('password field is obscured with a show/hide toggle', (tester) async {
    await pump(tester);
    await _openAccount(tester);
    await tester.tap(find.byKey(const Key('account-sign-in')));
    await tester.pumpAndSettle();
    EditableText field() => tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('sign-in-password')),
        matching: find.byType(EditableText),
      ),
    );
    expect(field().obscureText, isTrue);
    expect(field().autocorrect, isFalse);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(field().obscureText, isFalse);
  });

  testWidgets('signed in: profile shows the account; sign out returns to guest', (tester) async {
    await pump(tester);
    await _openAccount(tester);
    await _signIn(tester);
    expect(find.text(testEmail), findsOneWidget);
    expect(find.text('Not verified'), findsOneWidget);
    expect(store.session, isNotNull);
    await _signOut(tester);
    await _scrollTo(tester, find.byKey(const Key('account-guest-card')), up: true);
    expect(find.byKey(const Key('account-guest-card')), findsOneWidget);
    expect(store.session, isNull);
    expect(api.calls, contains('logout'));
  });

  testWidgets('workspace isolation: "keep separate" hides guest data until sign-out', (
    tester,
  ) async {
    await pump(tester, guestTask: true);
    expect(find.text('Guest task'), findsWidgets); // Today, as a guest
    await _openAccount(tester);
    await _signIn(tester);
    expect(find.text('Use this device\'s data with your account?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-separate')));
    await tester.pumpAndSettle();

    await tapTab(tester, 'Today');
    expect(find.text('Guest task'), findsNothing); // the account starts empty
    expect(files.exists('lifepilot'), isTrue); // guest data untouched on disk

    await tapTab(tester, 'Profile');
    await _signOut(tester);
    await tapTab(tester, 'Today');
    expect(find.text('Guest task'), findsWidgets); // back to guest data
  });

  testWidgets('workspace: importing copies guest data with consent and keeps the source', (
    tester,
  ) async {
    await pump(tester, guestTask: true);
    await _openAccount(tester);
    await _signIn(tester);
    await tester.tap(find.byKey(const Key('workspace-import')));
    await tester.pumpAndSettle();
    expect(find.textContaining('stored on the LifePilot server'), findsOneWidget);
    await tester.tap(find.byKey(const Key('upload-confirm')));
    await tester.pumpAndSettle();
    await tapTab(tester, 'Today');
    expect(find.text('Guest task'), findsWidgets); // copied into the account

    await tapTab(tester, 'Profile');
    await _signOut(tester);
    await tapTab(tester, 'Today');
    expect(find.text('Guest task'), findsWidgets); // guest source preserved
  });

  testWidgets('register leads to email verification', (tester) async {
    await pump(tester);
    await _openAccount(tester);
    await tester.tap(find.byKey(const Key('account-create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('register-email')), testEmail);
    await tester.enterText(find.byKey(const Key('register-password')), 'short');
    await tester.tap(find.byKey(const Key('register-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 10 characters'), findsOneWidget);
    expect(api.calls, isEmpty);

    await tester.enterText(find.byKey(const Key('register-password')), testPassword);
    await tester.tap(find.byKey(const Key('register-submit')));
    await tester.pumpAndSettle();
    expect(api.calls, ['register', 'login']);
    expect(find.text('Verify your email'), findsWidgets);
    await tester.enterText(find.byKey(const Key('verify-code')), 'abcd-2345');
    await tester.tap(find.byKey(const Key('verify-submit')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('verify:abcd-2345'));
    expect(find.text('Verified'), findsOneWidget);
  });

  testWidgets('account screens fit a small phone in Russian at 200% text', (tester) async {
    await pumpLifeApp(
      tester,
      size: const Size(320, 640),
      textScale: 2,
      deviceLocale: const Locale('ru'),
      overrides: [
        accountApiProvider.overrideWithValue(api),
        syncApiProvider.overrideWithValue(FakeSyncApi(FakeSyncServer())),
      ],
    );
    await tapTab(tester, 'Профиль');
    await _tapVisible(tester, find.byKey(const Key('account-open')));
    expect(tester.takeException(), isNull);
    await _tapVisible(tester, find.byKey(const Key('account-sign-in')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('signed-in, offline and sessions screens fit at 200% text in Russian', (
    tester,
  ) async {
    api.refreshError = networkDown; // restored session stays offline
    store.session = const StoredSession(
      refreshToken: 'lprt_stored',
      identity: CachedIdentity(userId: 'user-1', email: testEmail, emailVerified: false),
    );
    await pumpLifeApp(
      tester,
      size: const Size(320, 640),
      textScale: 2,
      deviceLocale: const Locale('ru'),
      prefs: {'workspace.account.user-1': 'lifepilot'},
      overrides: [
        accountApiProvider.overrideWithValue(api),
        sessionStoreProvider.overrideWithValue(store),
        restoredSessionProvider.overrideWithValue(store.session),
        syncApiProvider.overrideWithValue(FakeSyncApi(FakeSyncServer())),
      ],
    );
    await tapTab(tester, 'Профиль');
    await _scrollTo(tester, find.byKey(const Key('account-offline')));
    expect(tester.takeException(), isNull);
    expect(store.session, isNotNull); // offline never signs out
    await _tapVisible(tester, find.byKey(const Key('account-sessions')));
    expect(find.text('Это устройство'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sessions, export and deletion from the account screens', (tester) async {
    await pump(tester);
    await _openAccount(tester);
    await _signIn(tester);

    await _tapVisible(tester, find.byKey(const Key('account-sessions')));
    expect(find.text('This device'), findsOneWidget);
    await tester.tap(find.byKey(const Key('session-revoke-session-2')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('revoke:session-2'));
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _tapVisible(tester, find.byKey(const Key('account-data')));
    await tester.tap(find.byKey(const Key('account-export')));
    await tester.pumpAndSettle();
    expect(find.textContaining('lifepilot.account-export.v1'), findsOneWidget);

    // Let any transient snackbar (it floats over the bottom of the list) time out.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byKey(const Key('account-delete')));
    await tester.enterText(find.byKey(const Key('delete-password')), testPassword);
    await tester.tap(find.byKey(const Key('delete-confirm')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('delete:$testPassword'));
    expect(store.session, isNull);
    // The account's local workspace was removed (checkbox on by default); guest data stays.
    expect(
      files.dir.listSync(recursive: true).where((f) => f.path.contains('lifepilot_acct_')),
      isEmpty,
    );
    expect(files.exists('lifepilot'), isTrue);
    await _scrollTo(tester, find.byKey(const Key('account-guest-card')), up: true);
    expect(find.byKey(const Key('account-guest-card')), findsOneWidget);
  });
}
