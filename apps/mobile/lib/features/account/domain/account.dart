import 'package:flutter/foundation.dart';

import '../../../core/auth/session_store.dart';

/// The signed-in account as returned by `GET /users/me` (or cached for offline use).
@immutable
class AccountUser {
  const AccountUser({
    required this.id,
    required this.email,
    required this.emailVerified,
    this.displayName,
    this.preferredLanguage,
    this.timezone,
    this.pendingEmail,
    this.hasPassword = true,
    this.linkedProviders = const [],
  });

  factory AccountUser.fromJson(Map<String, dynamic> json) => AccountUser(
    id: json['id'] as String,
    email: json['email'] as String?,
    emailVerified: json['email_verified'] == true,
    displayName: json['display_name'] as String?,
    preferredLanguage: json['preferred_language'] as String?,
    timezone: json['timezone'] as String?,
    pendingEmail: json['pending_email'] as String?,
    hasPassword: json['has_password'] != false,
    linkedProviders: [
      for (final p in (json['linked_providers'] as List<Object?>? ?? const [])) p.toString(),
    ],
  );

  factory AccountUser.fromCache(CachedIdentity identity) => AccountUser(
    id: identity.userId,
    email: identity.email,
    emailVerified: identity.emailVerified,
    displayName: identity.displayName,
  );

  final String id;

  /// Null for accounts created with Telegram until the user adds and verifies an address.
  final String? email;
  final bool emailVerified;
  final String? displayName;
  final String? preferredLanguage;
  final String? timezone;

  /// An address the user added that is not verified yet (it is not [email] until then).
  final String? pendingEmail;
  final bool hasPassword;
  final List<String> linkedProviders;

  bool isLinked(String provider) => linkedProviders.contains(provider);

  /// Ways this account can sign in: a password (with an email) and linked providers.
  int get signInMethodCount => (hasPassword && email != null ? 1 : 0) + linkedProviders.length;

  CachedIdentity toCache() => CachedIdentity(
    userId: id,
    email: email,
    emailVerified: emailVerified,
    displayName: displayName,
  );
}

/// Result of login/refresh. The refresh token goes to secure storage only.
@immutable
class TokenGrant {
  const TokenGrant({
    required this.accessToken,
    required this.expiresIn,
    required this.refreshToken,
    required this.sessionId,
    required this.user,
  });

  factory TokenGrant.fromJson(Map<String, dynamic> json) => TokenGrant(
    accessToken: json['access_token'] as String,
    expiresIn: (json['expires_in'] as num).toInt(),
    refreshToken: json['refresh_token'] as String,
    sessionId: json['session_id'] as String,
    user: AccountUser.fromJson(json['user'] as Map<String, dynamic>),
  );

  final String accessToken;
  final int expiresIn;
  final String refreshToken;
  final String sessionId;
  final AccountUser user;
}

/// One signed-in device as listed by `GET /auth/sessions` (no token material).
@immutable
class AccountSession {
  const AccountSession({
    required this.id,
    required this.createdAt,
    required this.lastUsedAt,
    required this.current,
    this.deviceLabel,
  });

  factory AccountSession.fromJson(Map<String, dynamic> json) => AccountSession(
    id: json['id'] as String,
    deviceLabel: json['device_label'] as String?,
    createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
    lastUsedAt: DateTime.parse(json['last_used_at'] as String).toLocal(),
    current: json['current'] == true,
  );

  final String id;
  final String? deviceLabel;
  final DateTime createdAt;
  final DateTime lastUsedAt;
  final bool current;
}

/// Which sign-in methods the backend can serve (`GET /auth/providers`).
@immutable
class SignInProviders {
  const SignInProviders({this.google = false, this.apple = false, this.telegram = false});

  factory SignInProviders.fromJson(Map<String, dynamic> json) => SignInProviders(
    google: json['google'] == true,
    apple: json['apple'] == true,
    telegram: json['telegram'] == true,
  );

  /// Unknown (offline, older backend): nothing is offered as working.
  static const none = SignInProviders();

  final bool google;
  final bool apple;
  final bool telegram;
}

/// Where a browser-based provider sign-in ended, as reported in the app redirect.
enum BrowserAuthFailure { cancelled, expired, unavailable, failed }

class BrowserAuthException implements Exception {
  const BrowserAuthException(this.failure);

  final BrowserAuthFailure failure;
}

/// Started attempt: the browser opens [authorizationUrl].
@immutable
class BrowserAuthStart {
  const BrowserAuthStart({required this.transactionId, required this.authorizationUrl});

  factory BrowserAuthStart.fromJson(Map<String, dynamic> json) => BrowserAuthStart(
    transactionId: json['transaction_id'] as String,
    authorizationUrl: Uri.parse(json['authorization_url'] as String),
  );

  final String transactionId;
  final Uri authorizationUrl;
}

enum AccountStatus { guest, signedIn }

@immutable
class AccountState {
  const AccountState.guest()
    : status = AccountStatus.guest,
      user = null,
      offline = false,
      workspaceChoicePending = false;

  const AccountState.signedIn(
    AccountUser this.user, {
    this.offline = false,
    this.workspaceChoicePending = false,
  }) : status = AccountStatus.signedIn;

  final AccountStatus status;
  final AccountUser? user;

  /// The identity is cached and the server could not be reached; data stays local.
  final bool offline;

  /// First sign-in on a device that holds guest data: the user must choose.
  final bool workspaceChoicePending;

  bool get isSignedIn => status == AccountStatus.signedIn;

  AccountState copyWith({AccountUser? user, bool? offline, bool? workspaceChoicePending}) =>
      AccountState.signedIn(
        user ?? this.user!,
        offline: offline ?? this.offline,
        workspaceChoicePending: workspaceChoicePending ?? this.workspaceChoicePending,
      );
}
