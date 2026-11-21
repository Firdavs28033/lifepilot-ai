"""Profile, sessions (BOLA), export, deletion, audit hygiene, external identity."""

from __future__ import annotations

import hashlib
import json
import uuid
from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from typing import Any

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.infrastructure.database import utcnow
from app.modules.identity.external import OidcIdentityProvider
from app.modules.identity.models import (
    AuthSession,
    ExternalIdentity,
    SecurityAuditEvent,
    User,
    UserProfile,
)
from tests.auth_harness import PASSWORD, AuthHarness, auth_harness

ADA = "ada@example.com"
BOB = "bob@example.com"


@pytest.fixture
def h() -> Iterator[AuthHarness]:
    with auth_harness() as harness:
        yield harness


def _error(response) -> str:
    return response.json()["error"]["code"]


# ---- profile ---------------------------------------------------------------------------


def test_patch_me_updates_whitelisted_fields(h: AuthHarness) -> None:
    tokens = h.signup(ADA)
    response = h.client.patch(
        "/api/v1/users/me",
        headers=h.bearer(tokens),
        json={
            "display_name": "  Ada L.  ",
            "preferred_language": "ru",
            "timezone": "Asia/Tashkent",
        },
    )
    assert response.status_code == 200
    body = response.json()
    assert (body["display_name"], body["preferred_language"], body["timezone"]) == (
        "Ada L.",
        "ru",
        "Asia/Tashkent",
    )
    # Omitted fields are untouched; explicit null clears.
    cleared = h.client.patch(
        "/api/v1/users/me", headers=h.bearer(tokens), json={"display_name": None}
    ).json()
    assert cleared["display_name"] is None and cleared["timezone"] == "Asia/Tashkent"


@pytest.mark.parametrize(
    "body",
    [
        {"email": "evil@example.com"},
        {"account_status": "active"},
        {"email_verified": True},
        {"id": str(uuid.uuid4())},
        {"password_hash": "x"},
        {"timezone": "Mars/Olympus"},
        {"preferred_language": "de"},
        {"display_name": "x" * 81},
    ],
)
def test_patch_me_rejects_extra_fields(h: AuthHarness, body: dict) -> None:
    tokens = h.signup(ADA)
    response = h.client.patch("/api/v1/users/me", headers=h.bearer(tokens), json=body)
    assert response.status_code == 422
    me = h.client.get("/api/v1/users/me", headers=h.bearer(tokens)).json()
    assert me["email"] == ADA and me["email_verified"] is False


# ---- sessions and cross-account access ----------------------------------------------------


def test_sessions_list_has_no_token_material(h: AuthHarness) -> None:
    phone = h.signup(ADA, device="Phone")
    h.login(ADA, device="Laptop")
    response = h.client.get("/api/v1/auth/sessions", headers=h.bearer(phone))
    assert response.status_code == 200
    sessions = response.json()["sessions"]
    assert {s["device_label"] for s in sessions} == {"Phone", "Laptop"}
    assert [s["current"] for s in sessions if s["device_label"] == "Phone"] == [True]
    text = response.text
    assert "hash" not in text and "lprt_" not in text and phone["refresh_token"] not in text


def test_revoke_own_other_session(h: AuthHarness) -> None:
    phone = h.signup(ADA, device="Phone")
    laptop = h.login(ADA, device="Laptop").json()
    response = h.client.delete(
        f"/api/v1/auth/sessions/{laptop['session_id']}", headers=h.bearer(phone)
    )
    assert response.status_code == 204
    assert h.client.get("/api/v1/users/me", headers=h.bearer(laptop)).status_code == 401
    assert h.client.get("/api/v1/users/me", headers=h.bearer(phone)).status_code == 200


def test_cross_account_session_revocation_is_404(h: AuthHarness) -> None:
    ada = h.signup(ADA)
    bob = h.signup(BOB)
    response = h.client.delete(f"/api/v1/auth/sessions/{ada['session_id']}", headers=h.bearer(bob))
    assert response.status_code == 404  # indistinguishable from a non-existent id
    random_id = h.client.delete(f"/api/v1/auth/sessions/{uuid.uuid4()}", headers=h.bearer(bob))
    assert random_id.status_code == 404
    assert h.client.get("/api/v1/users/me", headers=h.bearer(ada)).status_code == 200
    bob_sessions = h.client.get("/api/v1/auth/sessions", headers=h.bearer(bob)).json()
    assert [s["id"] for s in bob_sessions["sessions"]] == [bob["session_id"]]


def test_cross_account_token_cannot_be_combined_with_other_session(h: AuthHarness) -> None:
    ada = h.signup(ADA)
    bob = h.signup(BOB)
    service = h.app.state.token_service
    forged = service.issue(uuid.UUID(bob["user"]["id"]), uuid.UUID(ada["session_id"]))
    response = h.client.get("/api/v1/users/me", headers=h.bearer(forged.token))
    assert response.status_code == 401 and _error(response) == "session_revoked"


def test_cross_account_profile_and_export_are_own_only(h: AuthHarness) -> None:
    ada = h.signup(ADA)
    bob = h.signup(BOB)
    h.client.patch("/api/v1/users/me", headers=h.bearer(ada), json={"display_name": "Ada"})
    bob_me = h.client.get("/api/v1/users/me", headers=h.bearer(bob)).json()
    assert bob_me["email"] == BOB and bob_me["display_name"] is None
    export = h.client.get("/api/v1/users/me/export", headers=h.bearer(bob)).text
    assert ADA not in export and ada["session_id"] not in export


# ---- export ----------------------------------------------------------------------------------


def test_export_contains_own_data_without_secrets(h: AuthHarness) -> None:
    tokens = h.signup(ADA, device="Phone")
    code = h.last_code(ADA)
    response = h.client.get("/api/v1/users/me/export", headers=h.bearer(tokens))
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    data = response.json()
    assert data["format"] == "lifepilot.account-export.v2"
    assert data["account"]["email"] == ADA
    assert data["sessions"][0]["device_label"] == "Phone"
    assert {e["type"] for e in data["security_events"]} >= {"account_created", "login_succeeded"}
    assert "Only synchronized" in data["local_data_note"]
    assert set(data["life_data"]) == {"task", "goal", "milestone", "habit", "habit_record"}
    text = json.dumps(data)
    for secret in (PASSWORD, code, tokens["refresh_token"], tokens["access_token"], "$argon2"):
        assert secret not in text
    assert "hash" not in text


# ---- deletion ------------------------------------------------------------------------------


def _counts(h: AuthHarness) -> dict[str, int]:
    async def q(s: AsyncSession) -> dict[str, int]:
        out = {}
        for model in (User, UserProfile, AuthSession, SecurityAuditEvent):
            out[model.__tablename__] = (
                await s.execute(select(func.count()).select_from(model))
            ).scalar_one()
        return out

    return h.db(q)


def test_delete_account_requires_password(h: AuthHarness) -> None:
    tokens = h.signup(ADA)
    for body in ({}, {"password": "wrong passphrase"}):
        response = h.client.request(
            "DELETE", "/api/v1/users/me", headers=h.bearer(tokens), json=body
        )
        assert response.status_code == 400 and _error(response) == "invalid_password"
    assert _counts(h)["users"] == 1


def test_delete_account_removes_data_and_anonymises_audit(h: AuthHarness) -> None:
    ada = h.signup(ADA)
    other_device = h.login(ADA).json()
    bob = h.signup(BOB)
    response = h.client.request(
        "DELETE", "/api/v1/users/me", headers=h.bearer(ada), json={"password": PASSWORD}
    )
    assert response.status_code == 204
    for tokens in (ada, other_device):
        assert h.client.get("/api/v1/users/me", headers=h.bearer(tokens)).status_code == 401
        assert h.refresh(tokens["refresh_token"]).status_code == 401
    assert h.login(ADA).status_code == 401
    counts = _counts(h)
    assert counts["users"] == counts["user_profiles"] == 1  # only Bob remains
    assert counts["auth_sessions"] == 1

    async def audit(s: AsyncSession) -> list[tuple[Any, str]]:
        rows = await s.execute(select(SecurityAuditEvent.user_id, SecurityAuditEvent.event_type))
        return list(rows.tuples())

    events = h.db(audit)
    ada_id = uuid.UUID(ada["user"]["id"])
    assert all(user_id != ada_id for user_id, _ in events)
    assert "account_deleted" in {t for u, t in events if u is None}
    assert h.client.get("/api/v1/users/me", headers=h.bearer(bob)).status_code == 200
    # The email can be registered again as a brand-new account.
    assert h.register(ADA).status_code == 202 and _counts(h)["users"] == 2


def test_audit_events_contain_no_secrets(h: AuthHarness) -> None:
    tokens = h.signup(ADA)
    h.login(ADA, password="wrong passphrase")
    h.refresh(tokens["refresh_token"])
    h.client.post("/api/v1/auth/forgot-password", json={"email": ADA})

    async def dump(s: AsyncSession) -> str:
        rows = (await s.execute(select(SecurityAuditEvent))).scalars()
        return "\n".join(f"{r.event_type} {r.details}" for r in rows)

    text = h.db(dump)
    assert "login_failed" in text and "password_reset_requested" in text
    for secret in (PASSWORD, "wrong passphrase", ADA, tokens["refresh_token"], "testclient"):
        assert secret not in text


# ---- external identity ------------------------------------------------------------------------


def test_oauth_not_configured_returns_503(h: AuthHarness) -> None:
    body = {"id_token": "x.y.z", "nonce": "n" * 32}
    for provider in ("google", "apple"):
        response = h.client.post(f"/api/v1/auth/oauth/{provider}", json=body)
        assert response.status_code == 503 and _error(response) == "provider_not_configured"
    assert h.client.post("/api/v1/auth/oauth/facebook", json=body).status_code == 404


class _LocalKeys:
    """Stands in for the provider's JWKS endpoint (no network, no real credentials)."""

    def __init__(self) -> None:
        self.private = rsa.generate_private_key(public_exponent=65537, key_size=2048)

    def get_signing_key_from_jwt(self, token: str) -> Any:
        class _Key:
            key = self.private.public_key()

        return _Key()


CLIENT_ID = "test-client.apps.example"
NONCE = "nonce-" + "a" * 26


def _id_token(keys: _LocalKeys, *, nonce: str = NONCE, **claims: Any) -> str:
    now = datetime.now(UTC)
    payload = {
        "iss": "https://accounts.google.com",
        "aud": CLIENT_ID,
        "sub": "google-subject-1",
        "email": "gina@example.com",
        "email_verified": True,
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(minutes=5)).timestamp()),
        "nonce": nonce,
    }
    payload.update(claims)
    return jwt.encode(payload, keys.private, algorithm="RS256", headers={"kid": "k"})


@pytest.fixture
def ext() -> Iterator[tuple[AuthHarness, _LocalKeys]]:
    keys = _LocalKeys()
    providers = {
        "google": OidcIdentityProvider(
            name="google",
            issuers=("https://accounts.google.com",),
            client_ids=[CLIENT_ID],
            keys=keys,
            hashed_nonce=False,
        ),
        "apple": OidcIdentityProvider(
            name="apple",
            issuers=("https://appleid.apple.com",),
            client_ids=[CLIENT_ID],
            keys=keys,
            hashed_nonce=True,
        ),
    }
    with auth_harness(providers=providers) as harness:
        yield harness, keys


def _oauth(h: AuthHarness, provider: str, token: str, nonce: str = NONCE) -> Any:
    return h.client.post(f"/api/v1/auth/oauth/{provider}", json={"id_token": token, "nonce": nonce})


def test_external_login_creates_verified_passwordless_account(ext) -> None:
    h, keys = ext
    first = _oauth(h, "google", _id_token(keys))
    assert first.status_code == 200
    user = first.json()["user"]
    assert user["email_verified"] is True and user["has_password"] is False
    assert user["linked_providers"] == ["google"]
    second = _oauth(h, "google", _id_token(keys))
    assert second.json()["user"]["id"] == user["id"]  # stable (provider, sub) identity


@pytest.mark.parametrize(
    "claims",
    [
        {"aud": "someone-else"},
        {"iss": "https://evil.example"},
        {"exp": int((datetime.now(UTC) - timedelta(hours=1)).timestamp())},
    ],
)
def test_external_token_rejected(ext, claims: dict) -> None:
    h, keys = ext
    response = _oauth(h, "google", _id_token(keys, **claims))
    assert response.status_code == 401 and _error(response) == "invalid_external_token"


def test_external_token_wrong_nonce_or_key_rejected(ext) -> None:
    h, keys = ext
    assert _error(_oauth(h, "google", _id_token(keys), nonce="x" * 32)) == "invalid_external_token"
    other = _LocalKeys()
    assert _error(_oauth(h, "google", _id_token(other))) == "invalid_external_token"
    hs = jwt.encode({"sub": "x", "nonce": NONCE}, "s" * 32, algorithm="HS256")
    assert _error(_oauth(h, "google", hs)) == "invalid_external_token"


def test_external_apple_uses_hashed_nonce(ext) -> None:
    h, keys = ext
    hashed = hashlib.sha256(NONCE.encode()).hexdigest()
    token = _id_token(
        keys, iss="https://appleid.apple.com", sub="apple-1", nonce=hashed, email_verified="true"
    )
    assert _oauth(h, "apple", token).status_code == 200
    raw = _id_token(keys, iss="https://appleid.apple.com", sub="apple-2", email="x@example.com")
    assert _error(_oauth(h, "apple", raw)) == "invalid_external_token"


def test_external_login_does_not_autolink(ext) -> None:
    h, keys = ext
    h.signup("gina@example.com")  # existing password account with the same email
    response = _oauth(h, "google", _id_token(keys))
    assert response.status_code == 409 and _error(response) == "account_link_required"

    async def linked(s: AsyncSession) -> int:
        return (await s.execute(select(func.count()).select_from(ExternalIdentity))).scalar_one()

    assert h.db(linked) == 0


def test_external_login_requires_verified_email(ext) -> None:
    h, keys = ext
    response = _oauth(h, "google", _id_token(keys, email_verified=False))
    assert _error(response) == "external_email_required"


def test_passwordless_delete_requires_recent_sign_in(ext) -> None:
    h, keys = ext
    tokens = _oauth(h, "google", _id_token(keys)).json()

    async def age(s: AsyncSession) -> None:
        await s.execute(update(AuthSession).values(created_at=utcnow() - timedelta(hours=1)))

    h.db(age)
    stale = h.client.request("DELETE", "/api/v1/users/me", headers=h.bearer(tokens), json={})
    assert stale.status_code == 403 and _error(stale) == "reauthentication_required"
    fresh = _oauth(h, "google", _id_token(keys)).json()
    ok = h.client.request("DELETE", "/api/v1/users/me", headers=h.bearer(fresh), json={})
    assert ok.status_code == 204
