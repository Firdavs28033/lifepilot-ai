import '../../../core/network/api_client.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/account.dart';

/// User-facing message for a failed account action. Server messages are never shown
/// verbatim; codes map to localized, non-revealing text.
String accountErrorMessage(AppLocalizations l10n, Object error) {
  if (error is BrowserAuthException) {
    return switch (error.failure) {
      BrowserAuthFailure.cancelled => l10n.accountTelegramCancelled,
      BrowserAuthFailure.expired => l10n.accountTelegramExpired,
      BrowserAuthFailure.unavailable => l10n.accountTelegramDown,
      BrowserAuthFailure.failed => l10n.accountTelegramFailed,
    };
  }
  if (error is! ApiException) return l10n.accountErrorGeneric;
  if (error.kind == ApiFailureKind.network || error.kind == ApiFailureKind.timeout) {
    return l10n.accountErrorNetwork;
  }
  return switch (error.code) {
    'invalid_credentials' => l10n.accountErrorCredentials,
    'rate_limited' => l10n.accountErrorRateLimited,
    'invalid_code' => l10n.accountErrorCode,
    'account_disabled' => l10n.accountErrorDisabled,
    'invalid_password' => l10n.accountErrorPassword,
    'reauthentication_required' => l10n.accountErrorReauth,
    'session_revoked' ||
    'invalid_refresh_token' ||
    'refresh_token_reused' ||
    'not_authenticated' => l10n.accountErrorSession,
    'provider_not_configured' => l10n.accountProviderUnavailableBody,
    'provider_unavailable' => l10n.accountTelegramDown,
    'auth_transaction_invalid' => l10n.accountErrorTransaction,
    'identity_in_use' => l10n.accountErrorIdentityInUse,
    'identity_already_linked' => l10n.accountErrorAlreadyLinked,
    'last_login_method' => l10n.accountErrorLastMethod,
    'email_in_use' => l10n.accountErrorEmailInUse,
    _ => l10n.accountErrorGeneric,
  };
}

/// Same rules as the server (docs/AUTHENTICATION.md §4): length only.
String? passwordProblem(AppLocalizations l10n, String value) {
  if (value.length < 10) return l10n.accountPasswordTooShort;
  if (value.length > 256) return l10n.accountPasswordTooLong;
  return null;
}

String? emailProblem(AppLocalizations l10n, String value) {
  final v = value.trim();
  final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v) && v.length <= 254;
  return ok ? null : l10n.accountEmailInvalid;
}
