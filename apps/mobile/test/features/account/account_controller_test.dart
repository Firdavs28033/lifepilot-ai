import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/features/account/application/account_controller.dart';
import 'package:lifepilot/features/account/domain/account.dart';

import '../../helpers/fake_account.dart';
import '../../helpers/test_app.dart';

class _Harness {
  _Harness({StoredSession? restored, bool guestHasData = false, Map<String, Object>? prefs})
    : api = FakeAccountApi(),
      store = InMemorySessionStore(restored),
      prefs = InMemoryPreferencesStore(prefs),
      workspaces = FakeWorkspaceSwitcher(hasData: guestHasData) {
    container = ProviderContainer(
      overrides: [
        accountApiProvider.overrideWithValue(api),
        sessionStoreProvider.overrideWithValue(store),
        restoredSessionProvider.overrideWithValue(restored),
        preferencesStoreProvider.overrideWithValue(this.prefs),
        workspaceSwitcherProvider.overrideWithValue(workspaces),
      ],
    );
    addTearDown(container.dispose);
  }

  final FakeAccountApi api;
  final InMemorySessionStore store;
  final InMemoryPreferencesStore prefs;
  final FakeWorkspaceSwitcher workspaces;
  late final ProviderContainer container;

  AccountController get controller => container.read(accountControllerProvider.notifier);
  AccountState get state => container.read(accountControllerProvider);
  WorkspaceRegistry get registry => container.read(workspaceRegistryProvider);
}

StoredSession _restored({String userId = 'user-1'}) => StoredSession(
  refreshToken: 'lprt_stored',
  identity: CachedIdentity(userId: userId, email: testEmail, emailVerified: false),
);

void main() {
  test('guest by default; nothing touches the network', () {
    final h = _Harness();
    expect(h.state.isSignedIn, isFalse);
    expect(h.api.calls, isEmpty);
  });

  test('sign in stores only the refresh token, in secure storage, never in preferences', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    expect(h.state.isSignedIn, isTrue);
    expect(h.store.session!.refreshToken, startsWith('lprt_'));
    expect(h.store.session!.encode(), isNot(contains('access-')));
    expect(h.controller.accessToken, contains('access-'));
    final prefsDump = h.prefs.values.toString();
    expect(prefsDump, isNot(contains('lprt_')));
    expect(prefsDump, isNot(contains('access-')));
    expect(prefsDump, isNot(contains(testPassword)));
  });

  test('first sign-in without guest data creates a separate account workspace', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    final file = h.registry.accountFile('user-1');
    expect(file, startsWith('accounts/lifepilot_acct_'));
    expect(h.workspaces.activeFile, file);
    expect(h.workspaces.owners[file], 'user-1');
    expect(h.state.workspaceChoicePending, isFalse);
  });

  test('first sign-in with guest data asks; the account always gets its own workspace', () async {
    final h = _Harness(guestHasData: true);
    await h.controller.signIn(testEmail, testPassword);
    expect(h.state.workspaceChoicePending, isTrue);
    expect(h.workspaces.activations, isEmpty); // nothing switched before the choice
    await h.controller.chooseWorkspace();
    final file = h.registry.accountFile('user-1')!;
    expect(file, startsWith('accounts/lifepilot_acct_'));
    expect(h.workspaces.activeFile, file);
    expect(h.workspaces.owners[file], 'user-1'); // bound for sync
    // Guest data is never re-assigned (import is a separate, consented step).
    expect(h.registry.guestFile, WorkspaceRegistry.defaultGuestFile);
    expect(h.state.workspaceChoicePending, isFalse);
  });

  test('"keep separate" leaves guest data for guest mode', () async {
    final h = _Harness(guestHasData: true);
    await h.controller.signIn(testEmail, testPassword);
    await h.controller.chooseWorkspace();
    expect(h.registry.accountFile('user-1'), startsWith('accounts/lifepilot_acct_'));
    expect(h.registry.guestFile, WorkspaceRegistry.defaultGuestFile);
    await h.controller.signOut();
    expect(h.workspaces.activeFile, WorkspaceRegistry.defaultGuestFile);
  });

  test('a second sign-in reuses the account workspace without asking', () async {
    final h = _Harness(
      guestHasData: true,
      prefs: {'workspace.account.user-1': 'lifepilot_acct_known'},
    );
    await h.controller.signIn(testEmail, testPassword);
    expect(h.state.workspaceChoicePending, isFalse);
    expect(h.workspaces.activeFile, 'lifepilot_acct_known');
  });

  test('another account never sees the first account workspace', () async {
    final h = _Harness(prefs: {'workspace.account.user-1': 'lifepilot_acct_one'});
    h.api.user = testUser(id: 'user-2');
    await h.controller.signIn(testEmail, testPassword);
    expect(h.workspaces.activeFile, isNot('lifepilot_acct_one'));
    expect(h.registry.accountFile('user-2'), isNot('lifepilot_acct_one'));
  });

  test('sign out switches to guest even when the server cannot be reached', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    h.api.logoutError = networkDown;
    await h.controller.signOut();
    expect(h.state.isSignedIn, isFalse);
    expect(h.store.session, isNull);
    expect(h.controller.accessToken, isNull);
    expect(h.workspaces.activeFile, WorkspaceRegistry.defaultGuestFile);
  });

  test('restored session shows the cached identity offline, then goes online', () async {
    final h = _Harness(
      restored: _restored(),
      prefs: {'workspace.account.user-1': 'lifepilot_acct_x'},
    );
    final gate = Completer<void>();
    h.api.refreshGate = gate;
    expect(h.state.isSignedIn, isTrue);
    expect(h.state.offline, isTrue);
    expect(h.state.user!.email, testEmail);
    gate.complete();
    await pumpEventQueue();
    expect(h.state.offline, isFalse);
    expect(h.api.refreshTokensSeen, ['lprt_stored']);
    expect(h.store.session!.refreshToken, isNot('lprt_stored')); // rotated and saved
  });

  test('network failure while refreshing keeps the session and local data', () async {
    final h = _Harness(
      restored: _restored(),
      prefs: {'workspace.account.user-1': 'lifepilot_acct_x'},
    );
    h.api.refreshError = networkDown;
    expect(h.state.offline, isTrue); // builds the controller; resume() runs next
    await pumpEventQueue();
    expect(h.state.isSignedIn, isTrue);
    expect(h.state.offline, isTrue);
    expect(h.store.session, isNotNull);
    expect(h.workspaces.activations, isEmpty);
  });

  test('server rejection (401) ends the session and returns to guest data', () async {
    final h = _Harness(
      restored: _restored(),
      prefs: {'workspace.account.user-1': 'lifepilot_acct_x'},
    );
    h.api.refreshError = apiError(401, 'refresh_token_reused');
    expect(h.state.isSignedIn, isTrue); // builds the controller; resume() runs next
    await pumpEventQueue();
    expect(h.api.calls, ['refresh']);
    expect(h.state.isSignedIn, isFalse);
    expect(h.store.session, isNull);
    expect(h.workspaces.activeFile, WorkspaceRegistry.defaultGuestFile);
  });

  test('refresh is single-flight: concurrent callers share one request', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    final gate = Completer<void>();
    h.api.refreshGate = gate;
    final results = [
      h.controller.refreshAccessToken(),
      h.controller.refreshAccessToken(),
      h.controller.refreshAccessToken(),
    ];
    gate.complete();
    final tokens = await Future.wait(results);
    expect(h.api.calls.where((c) => c == 'refresh'), hasLength(1));
    expect(tokens.toSet(), hasLength(1));
    // A later refresh is a new request with the rotated token.
    await h.controller.refreshAccessToken();
    expect(h.api.calls.where((c) => c == 'refresh'), hasLength(2));
    expect(h.api.refreshTokensSeen[0], isNot(h.api.refreshTokensSeen[1]));
  });

  test('a restored session without a workspace choice asks again', () {
    final h = _Harness(restored: _restored(), guestHasData: true);
    h.api.refreshGate = Completer<void>(); // keep it offline for this check
    expect(h.state.workspaceChoicePending, isTrue);
  });

  test('verify email reloads the account', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    await h.controller.verifyEmail('ABCD2345');
    expect(h.state.user!.emailVerified, isTrue);
    expect(h.store.session!.identity.emailVerified, isTrue);
  });

  test('register then sign in; generic failure surfaces as an error', () async {
    final h = _Harness();
    await h.controller.register(email: ' $testEmail ', password: testPassword);
    expect(h.api.calls, ['register', 'login']);
    final h2 = _Harness();
    h2.api.loginError = apiError(401, 'invalid_credentials');
    await expectLater(
      h2.controller.register(email: testEmail, password: testPassword),
      throwsA(isA<Object>()),
    );
    expect(h2.state.isSignedIn, isFalse);
  });

  test('delete account signs out locally after the server confirms', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    await h.controller.deleteAccount(testPassword);
    expect(h.api.calls, contains('delete:$testPassword'));
    expect(h.state.isSignedIn, isFalse);
    expect(h.store.session, isNull);
  });

  test('failed deletion keeps the account signed in', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    h.api.deleteError = apiError(400, 'invalid_password');
    await expectLater(h.controller.deleteAccount('wrong passphrase'), throwsA(isA<Object>()));
    expect(h.state.isSignedIn, isTrue);
    expect(h.store.session, isNotNull);
  });

  test('remove local data signs out and deletes only this account workspace', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    final file = h.registry.accountFile('user-1')!;
    await h.controller.removeLocalData();
    expect(h.state.isSignedIn, isFalse);
    expect(h.workspaces.activeFile, WorkspaceRegistry.defaultGuestFile);
    expect(h.workspaces.deleted, [file]);
    expect(h.registry.accountFile('user-1'), isNull);
  });

  test('account deletion can keep or remove the local workspace', () async {
    final keep = _Harness();
    await keep.controller.signIn(testEmail, testPassword);
    await keep.controller.deleteAccount(testPassword, removeLocalData: false);
    expect(keep.workspaces.deleted, isEmpty);

    final remove = _Harness();
    await remove.controller.signIn(testEmail, testPassword);
    final file = remove.registry.accountFile('user-1')!;
    await remove.controller.deleteAccount(testPassword);
    expect(remove.workspaces.deleted, [file]);
  });

  test('accessTokenFor binds tokens to one account', () async {
    final h = _Harness();
    await h.controller.signIn(testEmail, testPassword);
    expect(h.controller.accessTokenFor('user-1'), isNotNull);
    expect(h.controller.accessTokenFor('someone-else'), isNull);
    await h.controller.signOut();
    expect(h.controller.accessTokenFor('user-1'), isNull);
  });
}
