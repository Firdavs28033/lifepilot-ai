"""Security primitives: password hashing, token hashing, JWT access tokens, one-time codes.

Only maintained libraries are used (argon2-cffi, PyJWT, ``secrets``, ``hmac``). Nothing in
this module logs secrets. See docs/AUTHENTICATION.md for the decisions behind each value.
"""

from __future__ import annotations

import hashlib
import hmac
import secrets
import uuid
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from functools import lru_cache

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError

from app.core.config import Settings

# ---- Passwords ---------------------------------------------------------------------

PASSWORD_MIN_LENGTH = 10
PASSWORD_MAX_LENGTH = 256
# Byte cap applied before hashing (multi-byte characters) to bound hashing cost.
PASSWORD_MAX_BYTES = 1024

# argon2-cffi defaults: Argon2id, t=3, m=64 MiB, p=4 (RFC 9106 / OWASP-compliant).
_hasher = PasswordHasher()


def password_problem(password: str) -> str | None:
    """Policy check: length only (no composition rules). Returns a reason or None."""
    if len(password) < PASSWORD_MIN_LENGTH:
        return "too_short"
    if len(password) > PASSWORD_MAX_LENGTH or len(password.encode()) > PASSWORD_MAX_BYTES:
        return "too_long"
    return None


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(password_hash: str, password: str) -> bool:
    if len(password.encode()) > PASSWORD_MAX_BYTES:
        return False
    try:
        return _hasher.verify(password_hash, password)
    except (VerifyMismatchError, VerificationError, InvalidHashError):
        return False


def password_needs_rehash(password_hash: str) -> bool:
    return _hasher.check_needs_rehash(password_hash)


@lru_cache(maxsize=1)
def _dummy_hash() -> str:
    return _hasher.hash(secrets.token_urlsafe(16))


def burn_password_verification(password: str) -> None:
    """Spend the same time as a real verification (unknown account: no timing oracle)."""
    verify_password(_dummy_hash(), password[:PASSWORD_MAX_LENGTH])


# ---- Opaque tokens and one-time codes ---------------------------------------------

REFRESH_TOKEN_PREFIX = "lprt_"  # noqa: S105 - public format prefix, not a secret
# 31 symbols without look-alikes (no 0/O, 1/I/L): ~39.6 bits for 8 characters.
CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
CODE_LENGTH = 8


def new_refresh_token() -> str:
    return REFRESH_TOKEN_PREFIX + secrets.token_urlsafe(32)


def new_one_time_code() -> str:
    return "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LENGTH))


def normalize_code(code: str) -> str:
    return "".join(ch for ch in code.upper() if ch.isalnum())


def keyed_hash(key: bytes, value: str) -> str:
    """HMAC-SHA256: database dumps alone cannot be used to test guesses."""
    return hmac.new(key, value.encode(), hashlib.sha256).hexdigest()


def constant_time_equals(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode(), b.encode())


# ---- Access tokens (JWT) -----------------------------------------------------------

ALLOWED_ALGORITHMS = ["HS256"]
TOKEN_LEEWAY_SECONDS = 10


class AccessTokenError(Exception):
    """Invalid access token. ``reason`` is ``expired`` or ``invalid`` (never details)."""

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


@dataclass(frozen=True)
class AccessClaims:
    user_id: uuid.UUID
    session_id: uuid.UUID
    issued_at: datetime


@dataclass(frozen=True)
class IssuedAccessToken:
    token: str
    expires_at: datetime


class AccessTokenService:
    def __init__(self, settings: Settings) -> None:
        self._keys = settings.signing_keys()
        self._active_kid = settings.jwt_active_kid or ""
        self._issuer = settings.jwt_issuer
        self._audience = settings.jwt_audience
        self._ttl = timedelta(seconds=settings.access_token_ttl_seconds)

    def issue(
        self, user_id: uuid.UUID, session_id: uuid.UUID, now: datetime | None = None
    ) -> IssuedAccessToken:
        now = now or datetime.now(UTC)
        expires = now + self._ttl
        payload = {
            "iss": self._issuer,
            "aud": self._audience,
            "sub": str(user_id),
            "sid": str(session_id),
            "iat": int(now.timestamp()),
            "nbf": int(now.timestamp()),
            "exp": int(expires.timestamp()),
            "jti": uuid.uuid4().hex,
            "typ": "access",
        }
        token = jwt.encode(
            payload,
            self._keys[self._active_kid],
            algorithm="HS256",
            headers={"kid": self._active_kid},
        )
        return IssuedAccessToken(token=token, expires_at=expires)

    def verify(self, token: str) -> AccessClaims:
        try:
            header = jwt.get_unverified_header(token)
            kid = header.get("kid")
            if header.get("alg") not in ALLOWED_ALGORITHMS or kid not in self._keys:
                raise AccessTokenError("invalid")
            claims = jwt.decode(
                token,
                self._keys[kid],
                algorithms=ALLOWED_ALGORITHMS,
                audience=self._audience,
                issuer=self._issuer,
                leeway=TOKEN_LEEWAY_SECONDS,
                options={"require": ["iss", "aud", "sub", "sid", "iat", "nbf", "exp", "jti"]},
            )
            if claims.get("typ") != "access":
                raise AccessTokenError("invalid")
            return AccessClaims(
                user_id=uuid.UUID(claims["sub"]),
                session_id=uuid.UUID(claims["sid"]),
                issued_at=datetime.fromtimestamp(int(claims["iat"]), UTC),
            )
        except jwt.ExpiredSignatureError as exc:
            raise AccessTokenError("expired") from exc
        except (jwt.PyJWTError, ValueError, KeyError, TypeError) as exc:
            raise AccessTokenError("invalid") from exc
