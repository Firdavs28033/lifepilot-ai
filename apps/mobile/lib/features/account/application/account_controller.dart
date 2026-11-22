import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_interceptor.dart';
import '../../../core/auth/browser_auth.dart';
import '../../../core/auth/session_store.dart';
import '../../../core/config/app_environment.dart';
import '../../../core/data/workspace.dart';
import '../../../core/network/api_client.dart';
import '../data/account_api.dart';
import '../domain/account.dart';

/// Authenticated client: the interceptor reads tokens from [accountControllerProvider] at
/// request time and refreshes them once on expiry. Shared by account and AI features.
final authenticatedApiClientProvider = Provider<ApiClient>((ref) {
  late final ApiClient authed;
  authed = ApiClient.fromEnvironment(
    ref.watch(appEnvironmentProvider),
    interceptors: [AuthInterceptor(_LazyTokenSource(ref), (options) => authed.retry(options))],
  );
  ref.onDispose(authed.close);
  return authed;
});

/// Builds the API with a public client and the authenticated client.
final accountApiProvider = Provider<AccountApi>((ref) {
  final public = ApiClient.fromEnvironment(ref.watch(appEnvironmentProvider));
  ref.onDispose(public.close);
  return AccountApi(public, ref.watch(authenticatedApiClientProvider));
});

class _LazyTokenSource implements AccessTokenSource {
  _LazyTokenSource(this._ref);

  final Ref _ref;

  AccountController get _controller => _ref.read(accountControllerProvider.notifier);

  @override
  String? get accessToken => _controller.accessToken;

  @override
  Future<String?> refreshAccessToken() => _controller.refreshAccessToken();
}

/// Session state machine: guest ⇄ signed in (online or offline).
///
/// * Guest mode is the default and never requires the network.
/// * Network failures never sign the user out or touch local data; only a server
///   answer that the session is invalid (401) ends it.
/// * The access token lives in memory only; the refresh token in [SessionStore].
class AccountController extends Notifier<AccountState> implements AccessTokenSource {
  String? _accessToken;
  String? _refreshToken;
  Future<String?>? _refreshing;

  AccountApi get _api => ref.read(accountApiProvider);
  SessionStore get _store => ref.read(sessionStoreProvider);
  WorkspaceRegistry get _registry => ref.read(workspaceRegistryProvider);
  WorkspaceSwitcher get _workspaces => ref.read(workspaceSwitcherProvider);

  @override
  AccountState build() {
    final restored = ref.read(restoredSessionProvider);
    if (restored == null) return const AccountState.guest();
    _refreshToken = restored.refreshToken;
    // Shown immediately (offline-capable); confirmed with the server in the background.
    Future.microtask(resume);
    return AccountState.signedIn(
      AccountUser.fromCache(restored.identity),
      offline: true,
      workspaceChoicePending: _registry.accountFile(restored.identity.userId) == null,
    );
  }

  @override
  String? get accessToken => _accessToken;

  /// The access token only if [userId] is still the signed-in account. The sync engine
  /// uses this so its requests can never carry another account's credentials.
  String? accessTokenFor(String userId) => state.user?.id == userId ? _accessToken : null;

  /// Re-validates a restored session (startup, or "retry" while offline).
  Future<void> resume() async {
    if (!state.isSignedIn) return;
    await refreshAccessToken();
  }

  /// Single-flight: concurrent callers share one refresh request.
  @override
  Future<String?> refreshAccessToken() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<String?> _refresh() async {
    final token = _refreshToken;
    if (token == null) return null;
    try {
      final grant = await _api.refresh(token);
      await _accept(grant);
      return grant.accessToken;
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        // Revoked, expired or replayed: the server ended this session.
        await _endLocalSession();
      } else if (state.isSignedIn) {
        state = state.copyWith(offline: true);
      }
      return null;
    }
  }

  Future<void> _accept(TokenGrant grant) async {
    _accessToken = grant.accessToken;
    _refreshToken = grant.refreshToken;
    await _store.write(
      StoredSession(refreshToken: grant.refreshToken, identity: grant.user.toCache()),
    );
    state = state.isSignedIn
        ? state.copyWith(user: grant.user, offline: false)
        : AccountState.signedIn(grant.user);
  }

  // ---- sign in / up ----------------------------------------------------------------

  Future<void> signIn(String email, String password) async {
    final grant = await _api.login(email.trim(), password);
    await _accept(grant);
    await _settleWorkspace(grant.user.id);
  }

  /// Registers, then signs in (the server answers registration generically, so a
  /// failed sign-in afterwards means the address already had an account).
  Future<void> register({
    required String email,
    required String password,
    String? displayName,
    String? preferredLanguage,
  }) async {
    await _api.register(
      email: email.trim(),
      password: password,
      displayName: displayName,
      preferredLanguage: preferredLanguage,
    );
    await signIn(email, password);
  }

  Future<void> _settleWorkspace(String userId) async {
    final file = _registry.accountFile(userId);
    if (file != null) {
      await _workspaces.activate(file);
    } else if (_workspaces.activeFile == _registry.guestFile && _workspaces.activeHasData) {
      state = state.copyWith(workspaceChoicePending: true);
      return;
    } else {
      await _workspaces.activate(await _registry.createAccountWorkspace(userId));
    }
    await _workspaces.bindOwner(userId);
    state = state.copyWith(workspaceChoicePending: false);
  }

  /// First sign-in with guest data on the device. The account always gets its own
  /// workspace; guest data stays in guest mode. Importing it is a separate, explicit
  /// step with its own consent screen (nothing is uploaded here).
  Future<void> chooseWorkspace() async {
    final user = state.user;
    if (user == null) return;
    await _workspaces.activate(await _registry.createAccountWorkspace(user.id));
    await _workspaces.bindOwner(user.id);
    state = state.copyWith(workspaceChoicePending: false);
  }

  // ---- Telegram (docs/TELEGRAM_AUTH_SETUP.md) -----------------------------------------

  /// Scheme of the redirect the backend sends the browser back to
  /// (`TELEGRAM_APP_REDIRECT_URI`, default `lifepilot://auth/telegram`).
  static const telegramCallbackScheme = 'lifepilot';

  /// Opens Telegram in the system browser and signs in with the result. Guest data is not
  /// uploaded: the usual workspace choice and import consent apply afterwards.
  Future<void> signInWithTelegram() async {
    final pkce = PkcePair.generate();
    final start = await _api.telegramStart(pkce.challenge);
    final handoff = await _browserStep(start);
    final grant = await _api.telegramComplete(
      transactionId: start.transactionId,
      handoffCode: handoff,
      codeVerifier: pkce.verifier,
    );
    final previous = state.user?.id;
    if (previous != null && previous != grant.user.id) {
      // Another account: end the old session locally first (its workspace is closed).
      await _endLocalSession();
    }
    await _accept(grant);
    await _settleWorkspace(grant.user.id);
  }

  /// Connects Telegram to the signed-in account (explicit; [password] when it has one).
  Future<void> linkTelegram({String? password}) async {
    final pkce = PkcePair.generate();
    final start = await _api.telegramLinkStart(pkce.challenge, password: password);
    final handoff = await _browserStep(start);
    final user = await _api.telegramLinkComplete(
      transactionId: start.transactionId,
      handoffCode: handoff,
      codeVerifier: pkce.verifier,
    );
    await _setUser(user);
  }

  Future<void> unlinkProvider(String provider, {String? password}) async =>
      _setUser(await _api.unlinkProvider(provider, password: password));

  /// Returns the one-time handoff code from the app redirect, or throws
  /// [BrowserAuthException] (cancelled, expired, failed, unavailable).
  Future<String> _browserStep(BrowserAuthStart start) async {
    final Uri back;
    try {
      back = await ref
          .read(browserAuthProvider)
          .authenticate(start.authorizationUrl, callbackScheme: telegramCallbackScheme);
    } on BrowserAuthCancelled {
      throw const BrowserAuthException(BrowserAuthFailure.cancelled);
    }
    final params = back.queryParameters;
    final handoff = params['handoff'];
    if (params['status'] == 'ok' &&
        params['transaction_id'] == start.transactionId &&
        handoff != null &&
        handoff.isNotEmpty) {
      return handoff;
    }
    throw BrowserAuthException(switch (params['status']) {
      'cancelled' => BrowserAuthFailure.cancelled,
      'expired' => BrowserAuthFailure.expired,
      'unavailable' => BrowserAuthFailure.unavailable,
      _ => BrowserAuthFailure.failed,
    });
  }

  // ---- email for accounts created without one ---------------------------------------

  Future<void> addEmail(String email) async {
    await _api.addEmail(email.trim());
    await _reloadUser();
  }

  Future<void> confirmEmail(String code) async => _setUser(await _api.confirmEmail(code.trim()));

  // ---- sign out / delete ------------------------------------------------------------

  /// Revokes the session on the server when reachable; always signs out locally.
  Future<void> signOut() async {
    try {
      if (_accessToken != null) await _api.logout().timeout(const Duration(seconds: 5));
    } on Object catch (error) {
      debugPrint('LifePilot logout request failed: ${error.runtimeType}');
    }
    await _endLocalSession();
  }

  Future<void> signOutEverywhere() async {
    await _api.logoutAll();
    await _endLocalSession();
  }

  /// Deletes the account on the server. With [removeLocalData] the account's workspace
  /// file is deleted from this device too; otherwise it stays (not shown).
  Future<void> deleteAccount(String? password, {bool removeLocalData = true}) async {
    final userId = state.user?.id;
    final file = userId == null ? null : _registry.accountFile(userId);
    await _api.deleteAccount(password);
    await _endLocalSession();
    if (removeLocalData && userId != null && file != null) await _removeWorkspace(userId, file);
  }

  /// Signs out and deletes this account's data from this device (not from the server).
  /// Guest data and other accounts' workspaces are untouched.
  Future<void> removeLocalData() async {
    final userId = state.user?.id;
    if (userId == null) return;
    final file = _registry.accountFile(userId);
    await signOut();
    if (file != null) await _removeWorkspace(userId, file);
  }

  Future<void> _removeWorkspace(String userId, String file) async {
    if (file == _registry.guestFile || file == _workspaces.activeFile) return;
    await _workspaces.deleteFile(file);
    await _registry.forgetAccount(userId);
  }

  Future<void> _endLocalSession() async {
    _accessToken = null;
    _refreshToken = null;
    await _store.clear();
    state = const AccountState.guest();
    // The next person on this phone sees guest data, never this account's.
    await _workspaces.activate(_registry.guestFile);
  }

  // ---- account actions ----------------------------------------------------------------

  Future<void> verifyEmail(String code) async {
    final email = state.user?.email;
    if (email == null) return;
    await _api.verifyEmail(email, code);
    await _reloadUser();
  }

  Future<void> resendVerification() async {
    final email = state.user?.email;
    if (email != null) await _api.resendVerification(email);
  }

  Future<void> updateDisplayName(String? name) async {
    final user = await _api.updateMe({'display_name': name});
    await _setUser(user);
  }

  Future<void> changePassword(String current, String next) => _api.changePassword(current, next);

  Future<void> _reloadUser() async => _setUser(await _api.me());

  Future<void> _setUser(AccountUser user) async {
    final token = _refreshToken;
    if (token != null) {
      await _store.write(StoredSession(refreshToken: token, identity: user.toCache()));
    }
    state = state.copyWith(user: user, offline: false);
  }
}

/// Sign-in methods the backend offers; [SignInProviders.none] when it cannot be reached.
final signInProvidersProvider = FutureProvider<SignInProviders>((ref) async {
  try {
    return await ref.watch(accountApiProvider).providers();
  } on ApiException {
    return SignInProviders.none;
  }
});

final accountControllerProvider = NotifierProvider<AccountController, AccountState>(
  AccountController.new,
);
