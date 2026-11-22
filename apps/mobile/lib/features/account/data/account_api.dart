import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../domain/account.dart';

/// HTTP calls of the identity API (`docs/AUTHENTICATION.md` §6).
///
/// [_public] sends no credentials; [_authed] carries the bearer token through
/// `AuthInterceptor`. Throws [ApiException] on failure.
class AccountApi {
  AccountApi(this._public, this._authed);

  final ApiClient _public;
  final ApiClient _authed;

  /// Generic, non-identifying label (no device names or model numbers).
  static String deviceLabel() => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iPhone / iPad',
    _ => 'LifePilot app',
  };

  Future<void> register({
    required String email,
    required String password,
    String? displayName,
    String? preferredLanguage,
  }) async {
    await _public.sendJson(
      'POST',
      '/api/v1/auth/register',
      body: {
        'email': email,
        'password': password,
        'display_name': ?displayName,
        'preferred_language': ?preferredLanguage,
      },
    );
  }

  Future<TokenGrant> login(String email, String password) async {
    final res = await _public.sendJson(
      'POST',
      '/api/v1/auth/login',
      body: {'email': email, 'password': password, 'device_label': deviceLabel()},
    );
    return TokenGrant.fromJson(res.data);
  }

  Future<TokenGrant> refresh(String refreshToken) async {
    final res = await _public.sendJson(
      'POST',
      '/api/v1/auth/refresh',
      body: {'refresh_token': refreshToken},
    );
    return TokenGrant.fromJson(res.data);
  }

  Future<void> verifyEmail(String email, String code) =>
      _public.sendJson('POST', '/api/v1/auth/verify-email', body: {'email': email, 'code': code});

  Future<void> resendVerification(String email) =>
      _public.sendJson('POST', '/api/v1/auth/resend-verification', body: {'email': email});

  Future<void> forgotPassword(String email) =>
      _public.sendJson('POST', '/api/v1/auth/forgot-password', body: {'email': email});

  Future<void> resetPassword(String email, String code, String newPassword) => _public.sendJson(
    'POST',
    '/api/v1/auth/reset-password',
    body: {'email': email, 'code': code, 'new_password': newPassword},
  );

  Future<AccountUser> me() async =>
      AccountUser.fromJson((await _authed.sendJson('GET', '/api/v1/users/me')).data);

  Future<AccountUser> updateMe(Map<String, Object?> changes) async => AccountUser.fromJson(
    (await _authed.sendJson('PATCH', '/api/v1/users/me', body: changes)).data,
  );

  Future<void> logout() => _authed.sendJson('POST', '/api/v1/auth/logout');

  Future<void> logoutAll() => _authed.sendJson('POST', '/api/v1/auth/logout-all');

  Future<void> changePassword(String current, String next) => _authed.sendJson(
    'POST',
    '/api/v1/auth/change-password',
    body: {'current_password': current, 'new_password': next},
  );

  Future<List<AccountSession>> sessions() async {
    final res = await _authed.sendJson('GET', '/api/v1/auth/sessions');
    return [
      for (final s in res.data['sessions'] as List<Object?>)
        AccountSession.fromJson(s! as Map<String, dynamic>),
    ];
  }

  Future<void> revokeSession(String id) =>
      _authed.sendJson('DELETE', '/api/v1/auth/sessions/${Uri.encodeComponent(id)}');

  Future<Map<String, dynamic>> export() async =>
      (await _authed.sendJson('GET', '/api/v1/users/me/export')).data;

  // ---- sign-in providers and Telegram (docs/TELEGRAM_AUTH_SETUP.md) --------------------

  Future<SignInProviders> providers() async =>
      SignInProviders.fromJson((await _public.sendJson('GET', '/api/v1/auth/providers')).data);

  /// Only the S256 challenge is sent; the verifier stays in memory on this device.
  Future<BrowserAuthStart> telegramStart(String codeChallenge) async {
    final res = await _public.sendJson(
      'POST',
      '/api/v1/auth/telegram/start',
      body: {
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
        'device_label': deviceLabel(),
      },
    );
    return BrowserAuthStart.fromJson(res.data);
  }

  Future<TokenGrant> telegramComplete({
    required String transactionId,
    required String handoffCode,
    required String codeVerifier,
  }) async {
    final res = await _public.sendJson(
      'POST',
      '/api/v1/auth/telegram/complete',
      body: {
        'transaction_id': transactionId,
        'handoff_code': handoffCode,
        'code_verifier': codeVerifier,
      },
    );
    return TokenGrant.fromJson(res.data);
  }

  Future<BrowserAuthStart> telegramLinkStart(String codeChallenge, {String? password}) async {
    final res = await _authed.sendJson(
      'POST',
      '/api/v1/auth/identities/telegram/link',
      body: {
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
        'password': ?password,
      },
    );
    return BrowserAuthStart.fromJson(res.data);
  }

  Future<AccountUser> telegramLinkComplete({
    required String transactionId,
    required String handoffCode,
    required String codeVerifier,
  }) async {
    final res = await _authed.sendJson(
      'POST',
      '/api/v1/auth/identities/telegram/link/complete',
      body: {
        'transaction_id': transactionId,
        'handoff_code': handoffCode,
        'code_verifier': codeVerifier,
      },
    );
    return AccountUser.fromJson(res.data);
  }

  Future<AccountUser> unlinkProvider(String provider, {String? password}) async {
    final res = await _authed.sendJson(
      'DELETE',
      '/api/v1/auth/identities/${Uri.encodeComponent(provider)}',
      body: {'password': ?password},
    );
    return AccountUser.fromJson(res.data);
  }

  /// For accounts without an email: sends a code to [email] (answered generically).
  Future<void> addEmail(String email) =>
      _authed.sendJson('POST', '/api/v1/users/me/email', body: {'email': email});

  Future<AccountUser> confirmEmail(String code) async => AccountUser.fromJson(
    (await _authed.sendJson('POST', '/api/v1/users/me/email/verify', body: {'code': code})).data,
  );

  Future<void> deleteAccount(String? password) =>
      _authed.sendJson('DELETE', '/api/v1/users/me', body: {'password': ?password});
}
