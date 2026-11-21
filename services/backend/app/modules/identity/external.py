"""External identity providers (Google, Apple) behind one provider-independent interface.

Configuration-blocked: a provider is only registered when its client IDs are configured
(``GOOGLE_CLIENT_IDS`` / ``APPLE_CLIENT_IDS``). Verification checks the ID token signature
against the provider's JWKS and the ``iss``, ``aud``, ``exp``, ``iat``, ``sub`` and ``nonce``
claims. Real provider sign-in has not been verified (see docs/EXTERNAL_IDENTITY_SETUP.md).
"""

from __future__ import annotations

import asyncio
import hashlib
import hmac
from dataclasses import dataclass
from typing import Any, Protocol

import jwt

from app.core.config import Settings

GOOGLE_ISSUERS = ("https://accounts.google.com", "accounts.google.com")
GOOGLE_JWKS_URL = "https://www.googleapis.com/oauth2/v3/certs"
APPLE_ISSUERS = ("https://appleid.apple.com",)
APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys"


class ExternalTokenError(Exception):
    """The ID token failed verification (details are never returned to clients)."""


@dataclass(frozen=True)
class ExternalClaims:
    subject: str
    email: str | None
    email_verified: bool


class IdentityProvider(Protocol):
    name: str

    async def verify(self, id_token: str, nonce: str) -> ExternalClaims: ...


class SigningKeySource(Protocol):
    """``jwt.PyJWKClient`` in production; a local key set in tests."""

    def get_signing_key_from_jwt(self, token: str) -> Any: ...


class OidcIdentityProvider:
    def __init__(
        self,
        *,
        name: str,
        issuers: tuple[str, ...],
        client_ids: list[str],
        keys: SigningKeySource,
        hashed_nonce: bool,
    ) -> None:
        self.name = name
        self._issuers = issuers
        self._client_ids = client_ids
        self._keys = keys
        # Apple puts SHA-256(raw nonce) in the token; Google puts the raw nonce.
        self._hashed_nonce = hashed_nonce

    def _verify_sync(self, id_token: str, nonce: str) -> ExternalClaims:
        try:
            header = jwt.get_unverified_header(id_token)
            if header.get("alg") != "RS256":
                raise ExternalTokenError("unexpected algorithm")
            key = self._keys.get_signing_key_from_jwt(id_token)
            claims = jwt.decode(
                id_token,
                key.key,
                algorithms=["RS256"],
                audience=self._client_ids,
                leeway=30,
                options={"require": ["iss", "aud", "exp", "iat", "sub"]},
            )
        except ExternalTokenError:
            raise
        except (jwt.PyJWTError, ValueError, KeyError, TypeError) as exc:
            raise ExternalTokenError("invalid token") from exc
        if claims.get("iss") not in self._issuers:
            raise ExternalTokenError("issuer")
        expected = hashlib.sha256(nonce.encode()).hexdigest() if self._hashed_nonce else nonce
        token_nonce = claims.get("nonce")
        if not isinstance(token_nonce, str) or not hmac.compare_digest(
            token_nonce.encode(), expected.encode()
        ):
            raise ExternalTokenError("nonce")
        verified = claims.get("email_verified")
        email = claims.get("email")
        return ExternalClaims(
            subject=str(claims["sub"]),
            email=email if isinstance(email, str) else None,
            email_verified=verified is True or verified == "true",
        )

    async def verify(self, id_token: str, nonce: str) -> ExternalClaims:
        # JWKS fetching is blocking network I/O (cached by PyJWKClient).
        return await asyncio.to_thread(self._verify_sync, id_token, nonce)


def build_identity_providers(settings: Settings) -> dict[str, IdentityProvider]:
    """Only configured providers are registered; others answer 503 provider_not_configured."""
    providers: dict[str, IdentityProvider] = {}
    if settings.google_client_ids:
        providers["google"] = OidcIdentityProvider(
            name="google",
            issuers=GOOGLE_ISSUERS,
            client_ids=settings.google_client_ids,
            keys=jwt.PyJWKClient(GOOGLE_JWKS_URL, cache_keys=True, timeout=5),
            hashed_nonce=False,
        )
    if settings.apple_client_ids:
        providers["apple"] = OidcIdentityProvider(
            name="apple",
            issuers=APPLE_ISSUERS,
            client_ids=settings.apple_client_ids,
            keys=jwt.PyJWKClient(APPLE_JWKS_URL, cache_keys=True, timeout=5),
            hashed_nonce=True,
        )
    return providers
