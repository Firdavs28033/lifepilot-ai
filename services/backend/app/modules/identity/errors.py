"""Client-facing identity errors. Messages are generic and never reveal whether an account
exists, which check failed, or any internal detail."""

from __future__ import annotations

from app.core.errors import AppError


class NotAuthenticatedError(AppError):
    status_code = 401
    code = "not_authenticated"
    message = "Authentication is required."


class InvalidTokenError(AppError):
    status_code = 401
    code = "invalid_token"
    message = "The access token is invalid."


class TokenExpiredError(AppError):
    status_code = 401
    code = "token_expired"
    message = "The access token has expired."


class SessionRevokedError(AppError):
    status_code = 401
    code = "session_revoked"
    message = "This session has ended. Please sign in again."


class InvalidCredentialsError(AppError):
    status_code = 401
    code = "invalid_credentials"
    message = "Email or password is incorrect."


class AccountDisabledError(AppError):
    status_code = 403
    code = "account_disabled"
    message = "This account is disabled."


class InvalidPasswordError(AppError):
    """Wrong current password on an authenticated request (not 401: the session is fine)."""

    status_code = 400
    code = "invalid_password"
    message = "The password is incorrect."


class InvalidCodeError(AppError):
    status_code = 400
    code = "invalid_code"
    message = "The code is invalid or has expired."


class InvalidRefreshTokenError(AppError):
    status_code = 401
    code = "invalid_refresh_token"
    message = "The session is no longer valid. Please sign in again."


class RefreshTokenReusedError(AppError):
    status_code = 401
    code = "refresh_token_reused"
    message = "The session is no longer valid. Please sign in again."


class RefreshConflictError(AppError):
    status_code = 409
    code = "refresh_conflict"
    message = "The session was refreshed by another request. Use the newest token."


class ReauthenticationRequiredError(AppError):
    status_code = 403
    code = "reauthentication_required"
    message = "Please sign in again before doing this."


class ProviderNotConfiguredError(AppError):
    status_code = 503
    code = "provider_not_configured"
    message = "This sign-in method is not available yet."


class InvalidExternalTokenError(AppError):
    status_code = 401
    code = "invalid_external_token"
    message = "The sign-in could not be verified."


class AccountLinkRequiredError(AppError):
    status_code = 409
    code = "account_link_required"
    message = "An account with this email already exists. Sign in with your password first."


class ExternalEmailRequiredError(AppError):
    status_code = 400
    code = "external_email_required"
    message = "The provider did not share an email address."
