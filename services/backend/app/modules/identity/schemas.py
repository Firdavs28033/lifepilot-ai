"""Request/response schemas for the identity module.

Every request model forbids unknown fields (mass-assignment protection). Validation errors
never echo the submitted values (see ``app.core.errors``).
"""

from __future__ import annotations

import unicodedata
import uuid
import zoneinfo
from datetime import datetime
from functools import lru_cache
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, EmailStr, Field

from app.core.security import PASSWORD_MAX_LENGTH, password_problem

SUPPORTED_LANGUAGES = ("en", "uz", "ru")


def normalize_email(email: str) -> str:
    return email.strip().lower()


def _new_password(value: str) -> str:
    problem = password_problem(value)
    if problem == "too_short":
        raise ValueError("Password must be at least 10 characters.")
    if problem == "too_long":
        raise ValueError("Password is too long.")
    return value


def _clean_label(value: str | None) -> str | None:
    if value is None:
        return None
    if any(unicodedata.category(ch).startswith("C") for ch in value):
        raise ValueError("Control characters are not allowed.")
    value = value.strip()
    return value or None


@lru_cache(maxsize=1)
def _timezones() -> frozenset[str]:
    return frozenset(zoneinfo.available_timezones())


def _timezone(value: str | None) -> str | None:
    if value is not None and value not in _timezones():
        raise ValueError("Unknown time zone.")
    return value


NewPassword = Annotated[str, Field(max_length=PASSWORD_MAX_LENGTH), AfterValidator(_new_password)]
# Existing passwords are only length-capped (older policies, no hints to attackers).
AnyPassword = Annotated[str, Field(min_length=1, max_length=PASSWORD_MAX_LENGTH)]
Label = Annotated[str | None, Field(default=None, max_length=80), AfterValidator(_clean_label)]
Code = Annotated[str, Field(min_length=1, max_length=32)]
Language = Literal["en", "uz", "ru"]


class _Request(BaseModel):
    model_config = ConfigDict(extra="forbid", str_max_length=8192)


class RegisterRequest(_Request):
    email: EmailStr
    password: NewPassword
    display_name: Label = None
    preferred_language: Language | None = None


class EmailRequest(_Request):
    email: EmailStr


class VerifyEmailRequest(_Request):
    email: EmailStr
    code: Code


class LoginRequest(_Request):
    email: EmailStr
    password: AnyPassword
    device_label: Label = None


class RefreshRequest(_Request):
    refresh_token: Annotated[str, Field(min_length=1, max_length=200)]


class ResetPasswordRequest(_Request):
    email: EmailStr
    code: Code
    new_password: NewPassword


class ChangePasswordRequest(_Request):
    current_password: AnyPassword
    new_password: NewPassword


class ExternalLoginRequest(_Request):
    id_token: Annotated[str, Field(min_length=1, max_length=8192)]
    nonce: Annotated[str, Field(min_length=16, max_length=256)]
    device_label: Label = None


# RFC 7636: S256 challenge = 43 base64url characters; verifier = 43-128 unreserved characters.
CodeChallenge = Annotated[str, Field(min_length=43, max_length=43, pattern=r"^[A-Za-z0-9_-]+$")]
CodeVerifier = Annotated[str, Field(min_length=43, max_length=128, pattern=r"^[A-Za-z0-9._~-]+$")]
HandoffCode = Annotated[str, Field(min_length=20, max_length=128, pattern=r"^[A-Za-z0-9_-]+$")]


class BrowserAuthStartRequest(_Request):
    """The app's own PKCE challenge: only the app that started the attempt can finish it."""

    code_challenge: CodeChallenge
    code_challenge_method: Literal["S256"] = "S256"
    device_label: Label = None


class LinkStartRequest(_Request):
    code_challenge: CodeChallenge
    code_challenge_method: Literal["S256"] = "S256"
    # Required when the account has a password (recent authentication).
    password: AnyPassword | None = None


class BrowserAuthCompleteRequest(_Request):
    transaction_id: uuid.UUID
    handoff_code: HandoffCode
    code_verifier: CodeVerifier


class UnlinkRequest(_Request):
    password: AnyPassword | None = None


class AddEmailRequest(_Request):
    email: EmailStr


class ConfirmEmailRequest(_Request):
    code: Code


class DeleteAccountRequest(_Request):
    password: AnyPassword | None = None


class UpdateMeRequest(_Request):
    """Only these fields can change. Explicit ``null`` clears a field."""

    display_name: Label = None
    preferred_language: Language | None = None
    timezone: Annotated[str | None, Field(default=None, max_length=64), AfterValidator(_timezone)]


# ---- Responses ------------------------------------------------------------------------


class AcceptedResponse(BaseModel):
    status: Literal["accepted"] = "accepted"
    message: str = "If the request can be processed, you will receive an email shortly."


class StatusResponse(BaseModel):
    status: str


class UserResponse(BaseModel):
    id: uuid.UUID
    email: str | None  # null for accounts created with Telegram (no email shared)
    email_verified: bool
    display_name: str | None
    preferred_language: str | None
    timezone: str | None
    pending_email: str | None = None  # an address added but not verified yet
    has_password: bool
    linked_providers: list[str]
    created_at: datetime


class BrowserAuthStartResponse(BaseModel):
    transaction_id: uuid.UUID
    authorization_url: str
    expires_at: datetime


class ProvidersResponse(BaseModel):
    """Which sign-in methods this deployment can serve (no configuration details)."""

    google: bool
    apple: bool
    telegram: bool


class TokenResponse(BaseModel):
    token_type: Literal["bearer"] = "bearer"  # noqa: S105 - OAuth token type name, not a secret
    access_token: str
    expires_in: int
    refresh_token: str
    refresh_expires_at: datetime
    session_id: uuid.UUID
    user: UserResponse


class SessionResponse(BaseModel):
    id: uuid.UUID
    device_label: str | None
    created_at: datetime
    last_used_at: datetime
    expires_at: datetime
    current: bool


class SessionListResponse(BaseModel):
    sessions: list[SessionResponse]
