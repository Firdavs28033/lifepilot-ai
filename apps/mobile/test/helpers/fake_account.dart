import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/browser_auth.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/network/api_client.dart';
import 'package:lifepilot/features/account/data/account_api.dart';
import 'package:lifepilot/features/account/domain/account.dart';

/// Test-only values (never real credentials).
const testEmail = 'ada@example.com';
const testPassword = 'correct horse battery';

AccountUser testUser({bool verified = false, String id = 'user-1', String? name}) =>
    AccountUser(id: id, email: testEmail, emailVerified: verified, displayName: name);

int _counter = 0;

TokenGrant testGrant({AccountUser? user}) {
  _counter++;
  return TokenGrant(
    accessToken: '${(user ?? testUser()).id}:access-$_counter',
    expiresIn: 900,
    refreshToken: 'lprt_refresh-$_counter',
    sessionId: 'session-1',
    user: user ?? testUser(),
  );
}

const networkDown = ApiException(ApiFailureKind.network);

ApiException apiError(int status, String code) =>
    ApiException(ApiFailureKind.client, statusCode: status, code: code);

/// Scriptable [AccountApi]: each call is recorded; behaviour is set per test.
class FakeAccountApi extends AccountApi {
  FakeAccountApi() : super(ApiClient(Dio()), ApiClient(Dio()));

  final calls = <String>[];
  AccountUser user = testUser();
  Object? loginError;
  Object? registerError;
  Object? refreshError;
  Object? logoutError;
  Object? verifyError;
  Object? deleteError;
  Completer<void>? refreshGate;
  final List<String> refreshTokensSeen = [];

  @override
  Future<void> register({
    required String email,
    required String password,
    String? displayName,
    String? preferredLanguage,
  }) async {
    calls.add('register');
    if (registerError != null) throw registerError!;
  }

  @override
  Future<TokenGrant> login(String email, String password) async {
    calls.add('login');
    if (loginError != null) throw loginError!;
    return testGrant(user: user);
  }

  @override
  Future<TokenGrant> refresh(String refreshToken) async {
    calls.add('refresh');
    refreshTokensSeen.add(refreshToken);
    await refreshGate?.future;
    if (refreshError != null) throw refreshError!;
    return testGrant(user: user);
  }

  @override
  Future<void> verifyEmail(String email, String code) async {
    calls.add('verify:$code');
    if (verifyError != null) throw verifyError!;
    user = testUser(verified: true, id: user.id);
  }

  @override
  Future<void> resendVerification(String email) async => calls.add('resend');

  @override
  Future<void> forgotPassword(String email) async => calls.add('forgot');

  @override
  Future<void> resetPassword(String email, String code, String newPassword) async =>
      calls.add('reset');

  @override
  Future<AccountUser> me() async {
    calls.add('me');
    return user;
  }

  @override
  Future<AccountUser> updateMe(Map<String, Object?> changes) async {
    calls.add('updateMe');
    user = AccountUser(
      id: user.id,
      email: user.email,
      emailVerified: user.emailVerified,
      displayName: changes['display_name'] as String?,
    );
    return user;
  }

  @override
  Future<void> logout() async {
    calls.add('logout');
    if (logoutError != null) throw logoutError!;
  }

  @override
  Future<void> logoutAll() async => calls.add('logoutAll');

  @override
  Future<void> changePassword(String current, String next) async => calls.add('changePassword');

  @override
  Future<List<AccountSession>> sessions() async => [
    AccountSession(
      id: 'session-1',
      deviceLabel: 'Android',
      createdAt: DateTime(2026, 11, 20),
      lastUsedAt: DateTime(2026, 11, 21),
      current: true,
    ),
    AccountSession(
      id: 'session-2',
      deviceLabel: 'iPhone / iPad',
      createdAt: DateTime(2026, 11, 1),
      lastUsedAt: DateTime(2026, 11, 2),
      current: false,
    ),
  ];

  @override
  Future<void> revokeSession(String id) async => calls.add('revoke:$id');

  @override
  Future<Map<String, dynamic>> export() async => {
    'format': 'lifepilot.account-export.v1',
    'account': {'email': testEmail},
  };

  // ---- Telegram ------------------------------------------------------------------------

  /// What `GET /auth/providers` reports (not recorded in [calls]: it is not an action).
  bool telegramAvailable = false;
  Object? telegramError;
  Object? linkError;
  Object? unlinkError;
  String? telegramChallenge;
  String? telegramVerifier;
  String? linkPassword;
  AccountUser? telegramUser;

  @override
  Future<SignInProviders> providers() async => SignInProviders(telegram: telegramAvailable);

  @override
  Future<BrowserAuthStart> telegramStart(String codeChallenge) async {
    calls.add('telegramStart');
    if (telegramError != null) throw telegramError!;
    telegramChallenge = codeChallenge;
    return BrowserAuthStart(
      transactionId: 'txn-1',
      authorizationUrl: Uri.parse('https://oauth.telegram.test/auth?state=s'),
    );
  }

  @override
  Future<TokenGrant> telegramComplete({
    required String transactionId,
    required String handoffCode,
    required String codeVerifier,
  }) async {
    calls.add('telegramComplete:$transactionId:$handoffCode');
    telegramVerifier = codeVerifier;
    return testGrant(user: telegramUser ?? user);
  }

  @override
  Future<BrowserAuthStart> telegramLinkStart(String codeChallenge, {String? password}) async {
    calls.add('telegramLinkStart');
    linkPassword = password;
    if (linkError != null) throw linkError!;
    telegramChallenge = codeChallenge;
    return BrowserAuthStart(
      transactionId: 'txn-1',
      authorizationUrl: Uri.parse('https://oauth.telegram.test/auth?state=s'),
    );
  }

  @override
  Future<AccountUser> telegramLinkComplete({
    required String transactionId,
    required String handoffCode,
    required String codeVerifier,
  }) async {
    calls.add('telegramLinkComplete');
    telegramVerifier = codeVerifier;
    user = _withProviders(user, [...user.linkedProviders, 'telegram']);
    return user;
  }

  @override
  Future<AccountUser> unlinkProvider(String provider, {String? password}) async {
    calls.add('unlink:$provider:$password');
    if (unlinkError != null) throw unlinkError!;
    user = _withProviders(user, [
      for (final p in user.linkedProviders)
        if (p != provider) p,
    ]);
    return user;
  }

  @override
  Future<void> addEmail(String email) async {
    calls.add('addEmail:$email');
    user = AccountUser(
      id: user.id,
      email: null,
      emailVerified: false,
      pendingEmail: email,
      hasPassword: user.hasPassword,
      linkedProviders: user.linkedProviders,
    );
  }

  @override
  Future<AccountUser> confirmEmail(String code) async {
    calls.add('confirmEmail:$code');
    if (verifyError != null) throw verifyError!;
    user = AccountUser(
      id: user.id,
      email: user.pendingEmail,
      emailVerified: true,
      hasPassword: user.hasPassword,
      linkedProviders: user.linkedProviders,
    );
    return user;
  }

  static AccountUser _withProviders(AccountUser u, List<String> providers) => AccountUser(
    id: u.id,
    email: u.email,
    emailVerified: u.emailVerified,
    displayName: u.displayName,
    pendingEmail: u.pendingEmail,
    hasPassword: u.hasPassword,
    linkedProviders: providers,
  );

  @override
  Future<void> deleteAccount(String? password) async {
    calls.add('delete:$password');
    if (deleteError != null) throw deleteError!;
  }
}

/// Records switches without opening databases (controller-level tests).
class FakeWorkspaceSwitcher implements WorkspaceSwitcher {
  FakeWorkspaceSwitcher({
    this.activeFile = WorkspaceRegistry.defaultGuestFile,
    this.hasData = false,
  });

  @override
  String activeFile;
  bool hasData;
  final List<String> activations = [];

  @override
  bool get activeHasData => hasData;

  @override
  Future<void> activate(String file) async {
    activations.add(file);
    if (file != activeFile) hasData = false;
    activeFile = file;
  }

  final Map<String, String> owners = {};
  final List<String> deleted = [];

  @override
  Future<bool> bindOwner(String userId) async {
    final current = owners[activeFile];
    owners[activeFile] ??= userId;
    return current == null || current == userId;
  }

  @override
  Future<void> deleteFile(String file) async {
    if (file == activeFile) throw StateError('open');
    deleted.add(file);
  }
}

/// File-backed databases in a temp directory, so a workspace survives being closed
/// and reopened (like on a device). Every opened database closes at teardown.
class TestWorkspaceFiles {
  TestWorkspaceFiles() : dir = Directory.systemTemp.createTempSync('lifepilot_ws_') {
    addTearDown(() async {
      for (final db in _opened) {
        await db.close();
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  }

  final Directory dir;
  final List<AppDatabase> _opened = [];

  AppDatabase open(String file) {
    final path = File('${dir.path}/$file.sqlite');
    path.parent.createSync(recursive: true);
    final db = AppDatabase(NativeDatabase(path));
    _opened.add(db);
    return db;
  }

  bool exists(String file) => File('${dir.path}/$file.sqlite').existsSync();

  Future<void> delete(String file) async {
    final f = File('${dir.path}/$file.sqlite');
    if (f.existsSync()) f.deleteSync();
  }
}

/// A Telegram-only account: no email, no password.
AccountUser telegramUser({String id = 'tg-user-1'}) => AccountUser(
  id: id,
  email: null,
  emailVerified: false,
  displayName: 'Telegram User',
  hasPassword: false,
  linkedProviders: const ['telegram'],
);

/// Stands in for the system browser: returns a scripted redirect or throws.
class FakeBrowserAuth implements BrowserAuth {
  FakeBrowserAuth({this.redirect});

  /// The app redirect returned after "the user approved in Telegram".
  Uri? redirect;
  bool cancel = false;
  final List<Uri> opened = [];

  static Uri ok({String transactionId = 'txn-1', String handoff = 'handoff-1'}) => Uri.parse(
    'lifepilot://auth/telegram?transaction_id=$transactionId&handoff=$handoff&status=ok',
  );

  @override
  Future<Uri> authenticate(Uri url, {required String callbackScheme}) async {
    opened.add(url);
    if (cancel) throw const BrowserAuthCancelled();
    return redirect ?? ok();
  }
}
