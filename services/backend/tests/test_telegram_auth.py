"""Telegram sign-in (Prompt 006.2): OIDC code flow + PKCE, handoff, linking, email-less accounts.

A local fake of Telegram's discovery and token endpoints (httpx.MockTransport) and a locally
generated RSA key stand in for oauth.telegram.org. Synthetic identities only; this does not
verify real Telegram sign-in (docs/TELEGRAM_AUTH_SETUP.md).
"""

from __future__ import annotations

import base64
import secrets
from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from typing import Any
from urllib.parse import parse_qs, urlsplit

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Environment
from app.infrastructure.database import utcnow
from app.modules.identity.models import (
    AuthSession,
    ExternalAuthTransaction,
    ExternalIdentity,
    SecurityAuditEvent,
    User,
)
from app.modules.identity.telegram import TelegramOidcClient, s256
from tests.auth_harness import PASSWORD, AuthHarness, auth_harness
from tests.conftest import make_settings

ISSUER = "https://oauth.telegram.test"
CLIENT_ID = "123456789"
CLIENT_SECRET = "test-telegram-secret-not-real"
REDIRECT_URI = "https://api.lifepilot.test/api/v1/auth/telegram/callback"
APP_URI = "lifepilot://auth/telegram"
VERIFIER = "app-verifier-" + "v" * 40


class _LocalKeys:
    def __init__(self) -> None:
        self.private = rsa.generate_private_key(public_exponent=65537, key_size=2048)

    def get_signing_key_from_jwt(self, token: str) -> Any:
        class _Key:
            key = self.private.public_key()

        return _Key()


class FakeTelegram:
    """Discovery + /auth + /token with single-use codes and PKCE, like the documented flow."""

    def __init__(self) -> None:
        self.keys = _LocalKeys()
        self.signer = self.keys.private
        self.subject = "tg-subject-1"
        self.claims: dict[str, Any] = {}
        self.algorithm = "RS256"
        self.codes: dict[str, tuple[str, str]] = {}
        self.token_calls = 0
        self.discovery_up = True

    def authorize(self, url: str) -> tuple[str, str]:
        """The user approves in Telegram: returns (code, state) for the callback."""
        query = {k: v[0] for k, v in parse_qs(urlsplit(url).query).items()}
        assert query["client_id"] == CLIENT_ID
        assert query["redirect_uri"] == REDIRECT_URI
        assert query["code_challenge_method"] == "S256"
        code = secrets.token_urlsafe(16)
        self.codes[code] = (query["code_challenge"], query["nonce"])
        return code, query["state"]

    def id_token(self, nonce: str) -> str:
        now = datetime.now(UTC)
        payload: dict[str, Any] = {
            "iss": ISSUER,
            "aud": CLIENT_ID,
            "sub": self.subject,
            "iat": int(now.timestamp()),
            "exp": int((now + timedelta(hours=1)).timestamp()),
            "nonce": nonce,
            "name": "Test User",
            "preferred_username": "test_user",
        }
        payload.update(self.claims)
        payload = {k: v for k, v in payload.items() if v is not None}
        if self.algorithm == "HS256":
            return jwt.encode(payload, "x" * 32, algorithm="HS256")
        return jwt.encode(payload, self.signer, algorithm=self.algorithm, headers={"kid": "k"})

    def handle(self, request: httpx.Request) -> httpx.Response:
        if request.url.path == "/.well-known/openid-configuration":
            if not self.discovery_up:
                return httpx.Response(503)
            return httpx.Response(
                200,
                json={
                    "issuer": ISSUER,
                    "authorization_endpoint": f"{ISSUER}/auth",
                    "token_endpoint": f"{ISSUER}/token",
                    "jwks_uri": f"{ISSUER}/.well-known/jwks.json",
                    "response_types_supported": ["code"],
                    "code_challenge_methods_supported": ["plain", "S256"],
                },
            )
        if request.url.path == "/token":
            self.token_calls += 1
            expected = base64.b64encode(f"{CLIENT_ID}:{CLIENT_SECRET}".encode()).decode()
            if request.headers.get("authorization") != f"Basic {expected}":
                return httpx.Response(401, json={"error": "invalid_client"})
            form = {k: v[0] for k, v in parse_qs(request.content.decode()).items()}
            entry = self.codes.pop(form.get("code", ""), None)  # single-use
            if entry is None or form.get("redirect_uri") != REDIRECT_URI:
                return httpx.Response(400, json={"error": "invalid_grant"})
            challenge, nonce = entry
            if s256(form.get("code_verifier", "")) != challenge:
                return httpx.Response(400, json={"error": "invalid_grant"})
            return httpx.Response(
                200,
                json={
                    "access_token": "tg-access-not-kept",
                    "token_type": "Bearer",
                    "expires_in": 3600,
                    "id_token": self.id_token(nonce),
                },
            )
        return httpx.Response(404)


@pytest.fixture
def tg() -> FakeTelegram:
    return FakeTelegram()


@pytest.fixture
def h(tg: FakeTelegram) -> Iterator[AuthHarness]:
    client = TelegramOidcClient(
        client_id=CLIENT_ID,
        client_secret=CLIENT_SECRET,
        redirect_uri=REDIRECT_URI,
        issuer=ISSUER,
        transport=httpx.MockTransport(tg.handle),
        keys=tg.keys,
    )
    with auth_harness(telegram=client, telegram_app_redirect_uri=APP_URI) as harness:
        yield harness


def _error(response: Any) -> str:
    return response.json()["error"]["code"]


def _start(h: AuthHarness, verifier: str = VERIFIER) -> dict[str, Any]:
    response = h.client.post(
        "/api/v1/auth/telegram/start",
        json={"code_challenge": s256(verifier), "device_label": "Android"},
    )
    assert response.status_code == 200, response.text
    return response.json()


def _callback(h: AuthHarness, **params: str) -> dict[str, str]:
    response = h.client.get("/api/v1/auth/telegram/callback", params=params, follow_redirects=False)
    assert response.status_code == 302
    assert response.headers["cache-control"] == "no-store"
    location = response.headers["location"]
    assert location.startswith(APP_URI + "?")
    return {k: v[0] for k, v in parse_qs(urlsplit(location).query).items()}


def _browser(h: AuthHarness, tg: FakeTelegram, start: dict[str, Any]) -> dict[str, str]:
    code, state = tg.authorize(start["authorization_url"])
    return _callback(h, code=code, state=state)


def _complete(
    h: AuthHarness, back: dict[str, str], verifier: str = VERIFIER, path: str = "telegram/complete"
) -> Any:
    return h.client.post(
        f"/api/v1/auth/{path}",
        json={
            "transaction_id": back["transaction_id"],
            "handoff_code": back.get("handoff", "x" * 43),
            "code_verifier": verifier,
        },
    )


def _login(h: AuthHarness, tg: FakeTelegram) -> dict[str, Any]:
    back = _browser(h, tg, _start(h))
    assert back["status"] == "ok"
    response = _complete(h, back)
    assert response.status_code == 200, response.text
    return response.json()


def _count(h: AuthHarness, model: Any) -> int:
    async def q(s: AsyncSession) -> int:
        return (await s.execute(select(func.count()).select_from(model))).scalar_one()

    return h.db(q)


# ---- sign-in -----------------------------------------------------------------------------


def test_start_builds_minimal_s256_authorization_url(h: AuthHarness) -> None:
    start = _start(h)
    url = urlsplit(start["authorization_url"])
    query = {k: v[0] for k, v in parse_qs(url.query).items()}
    assert f"{url.scheme}://{url.netloc}{url.path}" == f"{ISSUER}/auth"
    assert query["scope"] == "openid profile"  # no phone, no bot messaging
    assert query["response_type"] == "code"
    assert query["code_challenge_method"] == "S256"
    # Telegram's challenge is derived server-side; it is not the app's challenge.
    assert query["code_challenge"] != s256(VERIFIER)
    assert len(query["state"]) >= 40 and len(query["nonce"]) == 43
    assert CLIENT_SECRET not in start["authorization_url"]


def test_valid_login_creates_emailless_account(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = _login(h, tg)
    user = tokens["user"]
    assert user["email"] is None and user["email_verified"] is False
    assert user["has_password"] is False
    assert user["linked_providers"] == ["telegram"]
    assert user["display_name"] == "Test User"
    me = h.client.get("/api/v1/users/me", headers=h.bearer(tokens))
    assert me.status_code == 200 and me.json()["id"] == user["id"]

    # Returning user → same account; no duplicate identity.
    again = _login(h, tg)
    assert again["user"]["id"] == user["id"]
    assert _count(h, User) == 1 and _count(h, ExternalIdentity) == 1

    async def stored(s: AsyncSession) -> list[Any]:
        return list((await s.execute(select(ExternalAuthTransaction))).scalars())

    for row in h.db(stored):  # nothing personal kept after completion
        assert row.provider_subject is None and row.profile_name is None
        assert row.status == "completed"


def test_username_is_not_the_identity(h: AuthHarness, tg: FakeTelegram) -> None:
    first = _login(h, tg)
    tg.claims = {"preferred_username": "renamed", "name": "Other Name"}
    assert _login(h, tg)["user"]["id"] == first["user"]["id"]
    tg.subject = "tg-subject-2"
    tg.claims = {"preferred_username": "test_user"}  # same username, other subject
    assert _login(h, tg)["user"]["id"] != first["user"]["id"]


@pytest.mark.parametrize(
    "claims",
    [
        {"iss": "https://evil.example"},
        {"aud": "987654321"},
        {"exp": int((datetime.now(UTC) - timedelta(minutes=5)).timestamp())},
        {"iat": int((datetime.now(UTC) - timedelta(hours=2)).timestamp())},
        {"iat": int((datetime.now(UTC) + timedelta(hours=1)).timestamp())},
        {"sub": None},
        {"sub": ""},
        {"nonce": "n" * 43},
    ],
    ids=[
        "issuer",
        "audience",
        "expired",
        "stale-iat",
        "future-iat",
        "no-sub",
        "empty-sub",
        "nonce",
    ],
)
def test_invalid_id_tokens_are_rejected(
    h: AuthHarness, tg: FakeTelegram, claims: dict[str, Any]
) -> None:
    tg.claims = claims
    back = _browser(h, tg, _start(h))
    assert back["status"] == "failed" and "handoff" not in back
    assert _error(_complete(h, back)) == "auth_transaction_invalid"
    assert _count(h, User) == 0


def test_invalid_signature_and_algorithms_rejected(h: AuthHarness, tg: FakeTelegram) -> None:
    tg.signer = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    assert _browser(h, tg, _start(h))["status"] == "failed"
    tg.signer = tg.keys.private
    tg.algorithm = "HS256"
    assert _browser(h, tg, _start(h))["status"] == "failed"
    tg.algorithm = "RS512"  # valid signature, algorithm not pinned
    assert _browser(h, tg, _start(h))["status"] == "failed"
    assert _count(h, User) == 0


def test_missing_nonce_is_accepted_when_flow_is_otherwise_valid(
    h: AuthHarness, tg: FakeTelegram
) -> None:
    # Telegram documents nonce for its JS library only; state + PKCE protect the code flow.
    tg.claims = {"nonce": None}
    assert _login(h, tg)["user"]["linked_providers"] == ["telegram"]


def test_invalid_or_missing_state(h: AuthHarness, tg: FakeTelegram) -> None:
    _start(h)
    assert _callback(h, code="abc", state="not-a-real-state")["status"] == "expired"
    assert _callback(h, code="abc")["status"] == "failed"
    assert tg.token_calls == 0


def test_callback_replay_is_rejected(h: AuthHarness, tg: FakeTelegram) -> None:
    code, state = tg.authorize(_start(h)["authorization_url"])
    first = _callback(h, code=code, state=state)
    assert first["status"] == "ok"
    replay = _callback(h, code=code, state=state)
    assert replay["status"] == "expired" and "handoff" not in replay
    assert tg.token_calls == 1


def test_expired_transaction_rejected_at_callback(h: AuthHarness, tg: FakeTelegram) -> None:
    start = _start(h)

    async def expire(s: AsyncSession) -> None:
        await s.execute(
            update(ExternalAuthTransaction).values(expires_at=utcnow() - timedelta(seconds=1))
        )

    h.db(expire)
    assert _browser(h, tg, start)["status"] == "expired"
    assert tg.token_calls == 0


def test_cancelled_at_telegram(h: AuthHarness) -> None:
    start = _start(h)
    state = parse_qs(urlsplit(start["authorization_url"]).query)["state"][0]
    back = _callback(h, state=state, error="access_denied")
    assert back == {"transaction_id": start["transaction_id"], "status": "cancelled"}
    assert _error(_complete(h, back)) == "auth_transaction_invalid"


def test_pkce_failure_at_telegram(h: AuthHarness, tg: FakeTelegram) -> None:
    start = _start(h)
    code, state = tg.authorize(start["authorization_url"])
    tg.codes[code] = (s256("some-other-verifier-" + "z" * 30), tg.codes[code][1])
    assert _callback(h, code=code, state=state)["status"] == "failed"


def test_app_pkce_failure_burns_the_attempt(h: AuthHarness, tg: FakeTelegram) -> None:
    back = _browser(h, tg, _start(h))
    # Another app that intercepted the redirect has the handoff but not the verifier.
    wrong = _complete(h, back, verifier="intercepting-app-" + "w" * 40)
    assert _error(wrong) == "auth_transaction_invalid"
    assert _error(_complete(h, back)) == "auth_transaction_invalid"
    assert _count(h, User) == 0

    async def events(s: AsyncSession) -> list[str]:
        return list((await s.execute(select(SecurityAuditEvent.event_type))).scalars())

    assert "external_auth_pkce_failed" in h.db(events)


def test_handoff_replay_and_wrong_handoff_rejected(h: AuthHarness, tg: FakeTelegram) -> None:
    back = _browser(h, tg, _start(h))
    tampered = dict(back, handoff=back["handoff"][:-2] + "AA")
    assert _error(_complete(h, tampered)) == "auth_transaction_invalid"
    assert _complete(h, back).status_code == 200
    assert _error(_complete(h, back)) == "auth_transaction_invalid"
    assert _count(h, AuthSession) == 1


def test_handoff_expires(h: AuthHarness, tg: FakeTelegram) -> None:
    back = _browser(h, tg, _start(h))

    async def expire(s: AsyncSession) -> None:
        await s.execute(
            update(ExternalAuthTransaction).values(expires_at=utcnow() - timedelta(seconds=1))
        )

    h.db(expire)
    assert _error(_complete(h, back)) == "auth_transaction_invalid"


def test_disabled_account_cannot_sign_in(h: AuthHarness, tg: FakeTelegram) -> None:
    _login(h, tg)

    async def disable(s: AsyncSession) -> None:
        await s.execute(update(User).values(account_status="disabled"))

    h.db(disable)
    back = _browser(h, tg, _start(h))
    assert _error(_complete(h, back)) == "account_disabled"


def test_validation_of_start_and_complete_bodies(h: AuthHarness) -> None:
    bad = h.client.post("/api/v1/auth/telegram/start", json={"code_challenge": "short"})
    assert bad.status_code == 422
    plain = h.client.post(
        "/api/v1/auth/telegram/start",
        json={"code_challenge": s256(VERIFIER), "code_challenge_method": "plain"},
    )
    assert plain.status_code == 422
    extra = h.client.post(
        "/api/v1/auth/telegram/start",
        json={"code_challenge": s256(VERIFIER), "telegram_id": "1"},
    )
    assert extra.status_code == 422  # client-supplied profile data is never accepted


# ---- linking and unlinking ---------------------------------------------------------------


def _link(h: AuthHarness, tg: FakeTelegram, tokens: Any, password: str | None = PASSWORD) -> Any:
    body: dict[str, Any] = {"code_challenge": s256(VERIFIER)}
    if password is not None:
        body["password"] = password
    start = h.client.post(
        "/api/v1/auth/identities/telegram/link", json=body, headers=h.bearer(tokens)
    )
    assert start.status_code == 200, start.text
    back = _browser(h, tg, start.json())
    return h.client.post(
        "/api/v1/auth/identities/telegram/link/complete",
        json={
            "transaction_id": back["transaction_id"],
            "handoff_code": back["handoff"],
            "code_verifier": VERIFIER,
        },
        headers=h.bearer(tokens),
    )


def test_link_to_existing_account_then_sign_in_with_telegram(
    h: AuthHarness, tg: FakeTelegram
) -> None:
    tokens = h.signup("pat@example.com")
    linked = _link(h, tg, tokens)
    assert linked.status_code == 200 and linked.json()["linked_providers"] == ["telegram"]
    assert _login(h, tg)["user"]["id"] == tokens["user"]["id"]
    assert _count(h, User) == 1


def test_link_requires_password_or_recent_session(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = h.signup("pat@example.com")
    url = "/api/v1/auth/identities/telegram/link"
    body = {"code_challenge": s256(VERIFIER)}
    assert _error(h.client.post(url, json=body, headers=h.bearer(tokens))) == "invalid_password"
    wrong = dict(body, password="wrong password here")
    assert _error(h.client.post(url, json=wrong, headers=h.bearer(tokens))) == "invalid_password"
    assert h.client.post(url, json=body).status_code == 401

    # Telegram-only account: needs a recent sign-in instead of a password.
    tg.subject = "tg-subject-2"
    other = _login(h, tg)

    async def age(s: AsyncSession) -> None:
        await s.execute(update(AuthSession).values(created_at=utcnow() - timedelta(hours=1)))

    h.db(age)
    response = h.client.post(url, json=body, headers=h.bearer(other))
    assert _error(response) == "reauthentication_required"


def test_link_never_merges_accounts(h: AuthHarness, tg: FakeTelegram) -> None:
    telegram_user = _login(h, tg)
    tokens = h.signup("pat@example.com")
    response = _link(h, tg, tokens)
    assert _error(response) == "identity_in_use"
    assert _login(h, tg)["user"]["id"] == telegram_user["user"]["id"]
    assert (
        h.client.get("/api/v1/users/me", headers=h.bearer(tokens)).json()["linked_providers"] == []
    )


def test_link_already_linked(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = h.signup("pat@example.com")
    assert _link(h, tg, tokens).status_code == 200
    again = h.client.post(
        "/api/v1/auth/identities/telegram/link",
        json={"code_challenge": s256(VERIFIER), "password": PASSWORD},
        headers=h.bearer(tokens),
    )
    assert _error(again) == "identity_already_linked"


def test_link_transaction_bound_to_initiating_account(h: AuthHarness, tg: FakeTelegram) -> None:
    alice = h.signup("alice@example.com")
    bob = h.signup("bob@example.com")
    start = h.client.post(
        "/api/v1/auth/identities/telegram/link",
        json={"code_challenge": s256(VERIFIER), "password": PASSWORD},
        headers=h.bearer(alice),
    ).json()
    back = _browser(h, tg, start)
    body = {
        "transaction_id": back["transaction_id"],
        "handoff_code": back["handoff"],
        "code_verifier": VERIFIER,
    }
    as_bob = h.client.post(
        "/api/v1/auth/identities/telegram/link/complete", json=body, headers=h.bearer(bob)
    )
    assert _error(as_bob) == "auth_transaction_invalid"
    # A link attempt cannot be used as a sign-in either.
    assert _error(_complete(h, back)) == "auth_transaction_invalid"
    as_alice = h.client.post(
        "/api/v1/auth/identities/telegram/link/complete", json=body, headers=h.bearer(alice)
    )
    assert as_alice.status_code == 200
    assert _count(h, ExternalIdentity) == 1


def test_unlink_refuses_last_login_method(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = _login(h, tg)
    response = h.client.request(
        "DELETE", "/api/v1/auth/identities/telegram", json={}, headers=h.bearer(tokens)
    )
    assert _error(response) == "last_login_method"
    assert _count(h, ExternalIdentity) == 1


def test_unlink_with_password_remaining(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = h.signup("pat@example.com")
    assert _link(h, tg, tokens).status_code == 200
    url = "/api/v1/auth/identities/telegram"
    assert _error(h.client.request("DELETE", url, json={}, headers=h.bearer(tokens))) == (
        "invalid_password"
    )
    response = h.client.request(
        "DELETE", url, json={"password": PASSWORD}, headers=h.bearer(tokens)
    )
    assert response.status_code == 200 and response.json()["linked_providers"] == []
    missing = h.client.request("DELETE", url, json={"password": PASSWORD}, headers=h.bearer(tokens))
    assert missing.status_code == 404
    unknown = h.client.request(
        "DELETE", "/api/v1/auth/identities/facebook", json={}, headers=h.bearer(tokens)
    )
    assert unknown.status_code == 404


# ---- email-less accounts -----------------------------------------------------------------


def test_add_and_verify_email_later(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = _login(h, tg)
    auth = h.bearer(tokens)
    added = h.client.post("/api/v1/users/me/email", json={"email": "Tg@Example.com"}, headers=auth)
    assert added.status_code == 202
    me = h.client.get("/api/v1/users/me", headers=auth).json()
    assert me["email"] is None and me["pending_email"] == "Tg@example.com"
    wrong = h.client.post("/api/v1/users/me/email/verify", json={"code": "WRONG123"}, headers=auth)
    assert _error(wrong) == "invalid_code"
    code = h.last_code("Tg@example.com")
    done = h.client.post("/api/v1/users/me/email/verify", json={"code": code}, headers=auth)
    assert done.status_code == 200
    body = done.json()
    assert body["email"] == "Tg@example.com" and body["email_verified"] is True
    assert body["pending_email"] is None
    # With a verified email the user can set a password through the reset flow.
    assert (
        h.client.post("/api/v1/auth/forgot-password", json={"email": "tg@example.com"}).status_code
        == 202
    )
    again = h.client.post("/api/v1/users/me/email", json={"email": "x@example.com"}, headers=auth)
    assert _error(again) == "email_already_set"


def test_add_email_of_another_account_sends_notice_only(h: AuthHarness, tg: FakeTelegram) -> None:
    h.signup("owner@example.com")
    tokens = _login(h, tg)
    auth = h.bearer(tokens)
    response = h.client.post(
        "/api/v1/users/me/email", json={"email": "owner@example.com"}, headers=auth
    )
    assert response.status_code == 202  # same answer as for a free address
    assert [m.kind for m in h.emails("owner@example.com")][-1] == "register_existing"
    assert h.client.get("/api/v1/users/me", headers=auth).json()["pending_email"] is None


# ---- export, deletion, availability ------------------------------------------------------


def test_export_and_deletion_of_telegram_account(h: AuthHarness, tg: FakeTelegram) -> None:
    tokens = _login(h, tg)
    export = h.client.get("/api/v1/users/me/export", headers=h.bearer(tokens)).json()
    assert export["account"]["email"] is None
    assert [p["provider"] for p in export["linked_providers"]] == ["telegram"]
    assert tg.subject not in str(export)  # the provider subject is not exported data
    deleted = h.client.request("DELETE", "/api/v1/users/me", json={}, headers=h.bearer(tokens))
    assert deleted.status_code == 204
    assert _count(h, ExternalIdentity) == 0
    # Signing in again creates a new, empty account (deleted data is not restored).
    assert _login(h, tg)["user"]["id"] != tokens["user"]["id"]


def test_providers_endpoint(h: AuthHarness) -> None:
    body = h.client.get("/api/v1/auth/providers").json()
    assert body == {"google": False, "apple": False, "telegram": True}


def test_not_configured_is_unavailable() -> None:
    with auth_harness() as harness:
        assert harness.client.get("/api/v1/auth/providers").json()["telegram"] is False
        start = harness.client.post(
            "/api/v1/auth/telegram/start", json={"code_challenge": s256(VERIFIER)}
        )
        assert start.status_code == 503 and _error(start) == "provider_not_configured"
        complete = harness.client.post(
            "/api/v1/auth/telegram/complete",
            json={
                "transaction_id": "00000000-0000-0000-0000-000000000000",
                "handoff_code": "h" * 43,
                "code_verifier": VERIFIER,
            },
        )
        assert _error(complete) == "provider_not_configured"
        back = harness.client.get(
            "/api/v1/auth/telegram/callback",
            params={"code": "c", "state": "s"},
            follow_redirects=False,
        )
        assert back.status_code == 302 and "status=expired" in back.headers["location"]


def test_discovery_failure_is_provider_unavailable(h: AuthHarness, tg: FakeTelegram) -> None:
    tg.discovery_up = False
    response = h.client.post("/api/v1/auth/telegram/start", json={"code_challenge": s256(VERIFIER)})
    assert response.status_code == 503 and _error(response) == "provider_unavailable"


def test_tokens_never_in_redirects_or_logs(
    h: AuthHarness, tg: FakeTelegram, capsys: pytest.CaptureFixture[str]
) -> None:
    back = _browser(h, tg, _start(h))
    assert set(back) == {"transaction_id", "handoff", "status"}
    tokens = _complete(h, back).json()
    output = capsys.readouterr()
    for secret in (tokens["access_token"], tokens["refresh_token"], back["handoff"], CLIENT_SECRET):
        assert secret not in output.out and secret not in output.err


# ---- configuration -------------------------------------------------------------------------


def test_configuration_errors() -> None:
    enabled = make_settings(telegram_auth_enabled=True)
    assert any("TELEGRAM_CLIENT_ID" in e for e in enabled.security_config_errors())
    assert not enabled.telegram_configured
    ok = make_settings(
        telegram_auth_enabled=True,
        telegram_client_id=CLIENT_ID,
        telegram_client_secret=CLIENT_SECRET,
        telegram_redirect_uri=REDIRECT_URI,
    )
    assert ok.security_config_errors() == [] and ok.telegram_configured
    prod_http = make_settings(
        app_env=Environment.PRODUCTION,
        email_transport="disabled",
        rate_limit_backend="redis",
        telegram_auth_enabled=True,
        telegram_client_id=CLIENT_ID,
        telegram_client_secret=CLIENT_SECRET,
        telegram_redirect_uri="http://api.example/callback",
    )
    assert any("https" in e for e in prod_http.security_config_errors())
    bad_app = make_settings(
        telegram_auth_enabled=True,
        telegram_client_id=CLIENT_ID,
        telegram_client_secret=CLIENT_SECRET,
        telegram_redirect_uri=REDIRECT_URI,
        telegram_app_redirect_uri="javascript://x",
    )
    assert any("TELEGRAM_APP_REDIRECT_URI" in e for e in bad_app.security_config_errors())
    assert "telegram-secret" not in repr(ok)


def test_rejected_token_logs_reason_only(
    h: AuthHarness, tg: FakeTelegram, caplog: pytest.LogCaptureFixture
) -> None:
    tg.claims = {"aud": "987654321", "name": "Secret Person"}
    assert _browser(h, tg, _start(h))["status"] == "failed"
    logs = caplog.text + " ".join(str(r.msg) for r in caplog.records)
    assert "telegram_token_rejected" in logs and "InvalidAudienceError" in logs
    assert "Secret Person" not in logs and tg.subject not in logs
