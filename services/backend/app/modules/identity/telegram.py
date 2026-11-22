"""Telegram sign-in: OpenID Connect Authorization Code flow with PKCE S256.

Official documentation: https://core.telegram.org/bots/telegram-login. Endpoints come from the
discovery document (``{issuer}/.well-known/openid-configuration``); every endpoint must be
HTTPS on the issuer's host. The client secret is sent only to the token endpoint (HTTP Basic).

Configuration-blocked: real Telegram sign-in has not been verified (docs/TELEGRAM_AUTH_SETUP.md).
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Any, Protocol
from urllib.parse import urlencode, urlsplit

import httpx
import jwt

from app.core.config import Settings
from app.modules.identity.external import ExternalTokenError, SigningKeySource

SCOPES = "openid profile"  # no phone, no bot messaging (data minimisation)
ALGORITHMS = ("RS256",)  # pinned; BotFather's default. EdDSA/ES256K reject the profile scope.
LEEWAY_SECONDS = 30
MAX_TOKEN_AGE_SECONDS = 600  # an ID token older than this is not accepted (iat policy)


class TelegramUnavailableError(Exception):
    """Telegram could not be reached or answered unexpectedly (never shown to clients)."""


@dataclass(frozen=True)
class TelegramClaims:
    subject: str
    name: str | None


@dataclass(frozen=True)
class OidcMetadata:
    issuer: str
    authorization_endpoint: str
    token_endpoint: str
    jwks_uri: str


class TelegramAuth(Protocol):
    async def authorization_url(self, *, state: str, code_challenge: str, nonce: str) -> str: ...

    async def exchange_code(self, code: str, code_verifier: str) -> str: ...

    async def verify_id_token(self, id_token: str, nonce: str) -> TelegramClaims: ...


def s256(verifier: str) -> str:
    """RFC 7636 S256 code challenge."""
    digest = hashlib.sha256(verifier.encode("ascii")).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")


class TelegramOidcClient:
    def __init__(
        self,
        *,
        client_id: str,
        client_secret: str,
        redirect_uri: str,
        issuer: str,
        transport: httpx.AsyncBaseTransport | None = None,
        keys: SigningKeySource | None = None,
    ) -> None:
        self._client_id = client_id
        self._client_secret = client_secret
        self._redirect_uri = redirect_uri
        self._issuer = issuer.rstrip("/")
        self._transport = transport
        self._keys = keys
        self._metadata: OidcMetadata | None = None
        self._lock = asyncio.Lock()

    def _http(self) -> httpx.AsyncClient:
        return httpx.AsyncClient(
            transport=self._transport, timeout=10.0, follow_redirects=False, trust_env=False
        )

    async def metadata(self) -> OidcMetadata:
        async with self._lock:
            if self._metadata is None:
                self._metadata = await self._discover()
            return self._metadata

    async def _discover(self) -> OidcMetadata:
        url = f"{self._issuer}/.well-known/openid-configuration"
        try:
            async with self._http() as http:
                response = await http.get(url)
            response.raise_for_status()
            doc: dict[str, Any] = response.json()
        except (httpx.HTTPError, ValueError) as exc:
            raise TelegramUnavailableError("discovery") from exc
        host = urlsplit(self._issuer).netloc
        try:
            metadata = OidcMetadata(
                issuer=str(doc["issuer"]).rstrip("/"),
                authorization_endpoint=str(doc["authorization_endpoint"]),
                token_endpoint=str(doc["token_endpoint"]),
                jwks_uri=str(doc["jwks_uri"]),
            )
        except KeyError as exc:
            raise TelegramUnavailableError("discovery fields") from exc
        if metadata.issuer != self._issuer:
            raise TelegramUnavailableError("discovery issuer")
        endpoints = (metadata.authorization_endpoint, metadata.token_endpoint, metadata.jwks_uri)
        for endpoint in endpoints:
            parts = urlsplit(endpoint)
            if parts.scheme != "https" or parts.netloc != host:
                raise TelegramUnavailableError("discovery endpoint")
        if "S256" not in doc.get("code_challenge_methods_supported", []):
            raise TelegramUnavailableError("pkce")
        if self._keys is None:
            self._keys = jwt.PyJWKClient(metadata.jwks_uri, cache_keys=True, timeout=5)
        return metadata

    async def authorization_url(self, *, state: str, code_challenge: str, nonce: str) -> str:
        metadata = await self.metadata()
        query = urlencode(
            {
                "client_id": self._client_id,
                "redirect_uri": self._redirect_uri,
                "response_type": "code",
                "scope": SCOPES,
                "state": state,
                "nonce": nonce,
                "code_challenge": code_challenge,
                "code_challenge_method": "S256",
            }
        )
        return f"{metadata.authorization_endpoint}?{query}"

    async def exchange_code(self, code: str, code_verifier: str) -> str:
        """Server-side code exchange; returns the ID token. The code is single-use at Telegram."""
        metadata = await self.metadata()
        try:
            async with self._http() as http:
                response = await http.post(
                    metadata.token_endpoint,
                    auth=(self._client_id, self._client_secret),
                    data={
                        "grant_type": "authorization_code",
                        "code": code,
                        "redirect_uri": self._redirect_uri,
                        "client_id": self._client_id,
                        "code_verifier": code_verifier,
                    },
                    headers={"Accept": "application/json"},
                )
            if response.status_code >= 500:
                raise TelegramUnavailableError("token endpoint")
            body = response.json()
        except (httpx.HTTPError, ValueError) as exc:
            raise TelegramUnavailableError("token endpoint") from exc
        id_token = body.get("id_token") if isinstance(body, dict) else None
        if response.status_code != 200 or not isinstance(id_token, str) or not id_token:
            # invalid_grant: wrong/replayed code or failed PKCE verification at Telegram.
            raise ExternalTokenError("code exchange rejected")
        # The Telegram access token is not needed and is discarded here.
        return id_token

    async def verify_id_token(self, id_token: str, nonce: str) -> TelegramClaims:
        metadata = await self.metadata()
        keys = self._keys
        if keys is None:  # set by discovery
            raise TelegramUnavailableError("keys")
        return await asyncio.to_thread(
            verify_telegram_id_token,
            id_token,
            keys=keys,
            issuer=metadata.issuer,
            client_id=self._client_id,
            nonce=nonce,
        )


def verify_telegram_id_token(
    id_token: str,
    *,
    keys: SigningKeySource,
    issuer: str,
    client_id: str,
    nonce: str,
    now: datetime | None = None,
) -> TelegramClaims:
    """Signature (JWKS, pinned algorithms), iss, aud, exp, iat, sub and nonce."""
    try:
        header = jwt.get_unverified_header(id_token)
        if header.get("alg") not in ALGORITHMS:
            raise ExternalTokenError("unexpected algorithm")
        key = keys.get_signing_key_from_jwt(id_token)
        claims = jwt.decode(
            id_token,
            key.key,
            algorithms=list(ALGORITHMS),
            audience=client_id,
            issuer=issuer,
            leeway=LEEWAY_SECONDS,
            options={"require": ["iss", "aud", "exp", "iat", "sub"]},
        )
    except ExternalTokenError:
        raise
    except (jwt.PyJWTError, ValueError, KeyError, TypeError) as exc:
        raise ExternalTokenError("invalid token") from exc
    issued_at = claims.get("iat")
    current = (now or datetime.now(UTC)).timestamp()
    if not isinstance(issued_at, int | float) or current - issued_at > MAX_TOKEN_AGE_SECONDS:
        raise ExternalTokenError("stale token")
    subject = claims.get("sub")
    if not isinstance(subject, str | int) or isinstance(subject, bool) or not str(subject).strip():
        raise ExternalTokenError("subject")
    # Telegram documents `nonce` for its JS library only. When present it must match;
    # state + PKCE + server-side exchange protect the flow when it is absent.
    token_nonce = claims.get("nonce")
    if token_nonce is not None and (
        not isinstance(token_nonce, str)
        or not hmac.compare_digest(token_nonce.encode(), nonce.encode())
    ):
        raise ExternalTokenError("nonce")
    name = claims.get("name")
    return TelegramClaims(
        subject=str(subject).strip()[:255],
        name=(name.strip()[:80] or None) if isinstance(name, str) else None,
    )


def build_telegram_auth(settings: Settings) -> TelegramAuth | None:
    """None unless fully configured (the endpoints then answer 503 provider_not_configured)."""
    client_id, secret = settings.telegram_client_id, settings.telegram_client_secret
    redirect_uri = settings.telegram_redirect_uri
    if not settings.telegram_configured or not client_id or not secret or not redirect_uri:
        return None
    return TelegramOidcClient(
        client_id=client_id,
        client_secret=secret.get_secret_value(),
        redirect_uri=redirect_uri,
        issuer=settings.telegram_oidc_issuer,
    )
