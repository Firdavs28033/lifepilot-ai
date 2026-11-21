"""Identity API: registration, verification, login, refresh rotation, logout, passwords."""

from __future__ import annotations

from collections.abc import Iterator
from datetime import timedelta

import pytest
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.infrastructure.database import utcnow
from app.modules.identity.models import (
    AuthSession,
    EmailVerificationToken,
    RefreshTokenHistory,
    SecurityAuditEvent,
    User,
)
from tests.auth_harness import PASSWORD, AuthHarness, auth_harness

EMAIL = "ada@example.com"


@pytest.fixture
def h() -> Iterator[AuthHarness]:
    with auth_harness() as harness:
        yield harness


def _error(response) -> str:
    return response.json()["error"]["code"]


def _count_users(h: AuthHarness) -> int:
    async def q(s: AsyncSession) -> int:
        return (await s.execute(select(func.count()).select_from(User))).scalar_one()

    return h.db(q)


# ---- registration -------------------------------------------------------------------


def test_register_returns_generic_202_and_sends_code(h: AuthHarness) -> None:
    response = h.register(EMAIL, display_name="Ada", preferred_language="uz")
    assert response.status_code == 202
    assert response.json()["status"] == "accepted"
    assert response.headers["cache-control"] == "no-store"
    assert len(h.last_code(EMAIL)) == 8
    assert _count_users(h) == 1


def test_register_duplicate_is_generic(h: AuthHarness) -> None:
    first = h.register(EMAIL)
    second = h.register("ADA@Example.com", password="another passphrase")
    assert second.status_code == first.status_code == 202
    assert second.json() == first.json()
    assert _count_users(h) == 1
    assert [m.kind for m in h.email.outbox] == ["verify_email", "register_existing"]
    # The original password still works; the duplicate attempt changed nothing.
    assert h.login(EMAIL).status_code == 200


@pytest.mark.parametrize(
    ("body", "field"),
    [
        ({"email": EMAIL, "password": "too short"}, "body.password"),
        ({"email": EMAIL, "password": "x" * 257}, "body.password"),
        ({"email": "not-an-email", "password": PASSWORD}, "body.email"),
        ({"email": EMAIL, "password": PASSWORD, "account_status": "active"}, "body.account_status"),
        ({"email": EMAIL, "password": PASSWORD, "preferred_language": "xx"}, None),
        ({"email": EMAIL, "password": PASSWORD, "display_name": "bad\u0000name"}, None),
    ],
)
def test_register_validation_never_echoes_input(h: AuthHarness, body: dict, field) -> None:
    response = h.client.post("/api/v1/auth/register", json=body)
    assert response.status_code == 422
    assert _error(response) == "validation_error"
    if field:
        assert field in {d["field"] for d in response.json()["error"]["details"]}
    assert body["password"] not in response.text
    assert _count_users(h) == 0


# ---- login ----------------------------------------------------------------------------


def test_login_unknown_and_wrong_same_error(h: AuthHarness) -> None:
    h.register(EMAIL)
    unknown = h.login("nobody@example.com")
    wrong = h.login(EMAIL, password="wrong passphrase!")
    assert unknown.status_code == wrong.status_code == 401
    assert unknown.json()["error"]["code"] == wrong.json()["error"]["code"] == "invalid_credentials"
    assert unknown.json()["error"]["message"] == wrong.json()["error"]["message"]
    assert unknown.headers["www-authenticate"] == "Bearer"


def test_login_returns_token_pair_and_unverified_user(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL, device="Pixel")
    assert tokens["token_type"] == "bearer"
    assert tokens["expires_in"] == 900
    assert tokens["refresh_token"].startswith("lprt_")
    assert tokens["user"]["email"] == EMAIL
    assert tokens["user"]["email_verified"] is False
    assert tokens["user"]["has_password"] is True
    assert "password" not in str(tokens["user"]).replace("has_password", "")
    me = h.client.get("/api/v1/users/me", headers=h.bearer(tokens))
    assert me.status_code == 200 and me.json()["id"] == tokens["user"]["id"]


def test_login_is_case_insensitive_on_email(h: AuthHarness) -> None:
    h.register(EMAIL)
    assert h.login("  ADA@EXAMPLE.COM ").status_code == 200
    assert h.login("Ada@Example.com").status_code == 200


def test_disabled_account_cannot_login_or_use_tokens(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)

    async def disable(s: AsyncSession) -> None:
        await s.execute(update(User).values(account_status="disabled"))

    h.db(disable)
    assert _error(h.login(EMAIL)) == "account_disabled"
    assert _error(h.client.get("/api/v1/users/me", headers=h.bearer(tokens))) == (
        "account_disabled"
    )
    assert _error(h.refresh(tokens["refresh_token"])) == "invalid_refresh_token"


# ---- authentication of requests ---------------------------------------------------------


def test_missing_malformed_and_expired_access_tokens(h: AuthHarness) -> None:
    missing = h.client.get("/api/v1/users/me")
    assert missing.status_code == 401 and _error(missing) == "not_authenticated"
    basic = h.client.get("/api/v1/users/me", headers={"Authorization": "Basic abc"})
    assert _error(basic) == "not_authenticated"
    garbage = h.client.get("/api/v1/users/me", headers=h.bearer("not.a.jwt"))
    assert _error(garbage) == "invalid_token"

    tokens = h.signup(EMAIL)
    service = h.app.state.token_service
    from app.core.security import AccessTokenService

    assert isinstance(service, AccessTokenService)
    claims = service.verify(tokens["access_token"])
    expired = service.issue(claims.user_id, claims.session_id, now=utcnow() - timedelta(hours=1))
    response = h.client.get("/api/v1/users/me", headers=h.bearer(expired.token))
    assert response.status_code == 401 and _error(response) == "token_expired"


# ---- email verification -------------------------------------------------------------------


def test_verify_code_flow(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    code = h.last_code(EMAIL)
    bad = h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": "AAAA2222"})
    assert bad.status_code == 400 and _error(bad) == "invalid_code"
    ok = h.client.post(
        "/api/v1/auth/verify-email",
        json={"email": EMAIL, "code": code.lower()[:4] + "-" + code[4:]},
    )
    assert ok.status_code == 200 and ok.json() == {"status": "verified"}
    me = h.client.get("/api/v1/users/me", headers=h.bearer(tokens)).json()
    assert me["email_verified"] is True
    again = h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": code})
    assert _error(again) == "invalid_code"  # single use


def test_verify_code_unknown_email_same_error(h: AuthHarness) -> None:
    response = h.client.post(
        "/api/v1/auth/verify-email", json={"email": "ghost@example.com", "code": "ABCD2345"}
    )
    assert response.status_code == 400 and _error(response) == "invalid_code"


def test_verify_code_attempts_are_limited(h: AuthHarness) -> None:
    h.register(EMAIL)
    code = h.last_code(EMAIL)
    for _ in range(5):
        h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": "WRONG234"})
    response = h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": code})
    assert _error(response) == "invalid_code"  # code burned after 5 wrong attempts


def test_verify_code_expires(h: AuthHarness) -> None:
    h.register(EMAIL)
    code = h.last_code(EMAIL)

    async def expire(s: AsyncSession) -> None:
        await s.execute(
            update(EmailVerificationToken).values(expires_at=utcnow() - timedelta(seconds=1))
        )

    h.db(expire)
    response = h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": code})
    assert _error(response) == "invalid_code"


def test_resend_invalidates_previous_code_and_is_generic(h: AuthHarness) -> None:
    h.register(EMAIL)
    old = h.last_code(EMAIL)
    resend = h.client.post("/api/v1/auth/resend-verification", json={"email": EMAIL})
    ghost = h.client.post("/api/v1/auth/resend-verification", json={"email": "ghost@example.com"})
    assert resend.status_code == ghost.status_code == 202
    assert resend.json() == ghost.json()
    new = h.last_code(EMAIL)
    assert h.emails("ghost@example.com") == []
    assert new != old
    stale = h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": old})
    assert _error(stale) == "invalid_code"
    fresh = h.client.post("/api/v1/auth/verify-email", json={"email": EMAIL, "code": new})
    assert fresh.status_code == 200


# ---- refresh rotation ---------------------------------------------------------------------


def test_refresh_rotates_tokens(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    response = h.refresh(tokens["refresh_token"])
    assert response.status_code == 200
    rotated = response.json()
    assert rotated["refresh_token"] != tokens["refresh_token"]
    assert rotated["session_id"] == tokens["session_id"]
    assert rotated["refresh_expires_at"] == tokens["refresh_expires_at"]  # no sliding expiry
    assert h.client.get("/api/v1/users/me", headers=h.bearer(rotated)).status_code == 200
    assert h.refresh(rotated["refresh_token"]).status_code == 200


def test_concurrent_refresh_within_grace_is_conflict_not_revocation(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    first = h.refresh(tokens["refresh_token"])
    duplicate = h.refresh(tokens["refresh_token"])  # e.g. a second tab, same old token
    assert duplicate.status_code == 409 and _error(duplicate) == "refresh_conflict"
    assert h.refresh(first.json()["refresh_token"]).status_code == 200  # family still alive


def test_refresh_replay_revokes_family(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    rotated = h.refresh(tokens["refresh_token"]).json()

    async def age_history(s: AsyncSession) -> None:
        await s.execute(
            update(RefreshTokenHistory).values(rotated_at=utcnow() - timedelta(minutes=5))
        )

    h.db(age_history)
    replay = h.refresh(tokens["refresh_token"])  # attacker replays the stolen old token
    assert replay.status_code == 401 and _error(replay) == "refresh_token_reused"
    # The whole family is dead: the legitimate newest token and its access token too.
    assert _error(h.refresh(rotated["refresh_token"])) == "invalid_refresh_token"
    me = h.client.get("/api/v1/users/me", headers=h.bearer(rotated))
    assert _error(me) == "session_revoked"

    async def events(s: AsyncSession) -> list[str]:
        return list((await s.execute(select(SecurityAuditEvent.event_type))).scalars())

    assert "refresh_token_reuse_detected" in h.db(events)


def test_refresh_rejects_unknown_and_expired_tokens(h: AuthHarness) -> None:
    assert _error(h.refresh("lprt_not-a-real-token")) == "invalid_refresh_token"
    tokens = h.signup(EMAIL)

    async def expire(s: AsyncSession) -> None:
        await s.execute(update(AuthSession).values(expires_at=utcnow() - timedelta(seconds=1)))

    h.db(expire)
    assert _error(h.refresh(tokens["refresh_token"])) == "invalid_refresh_token"
    me = h.client.get("/api/v1/users/me", headers=h.bearer(tokens))
    assert _error(me) == "session_revoked"


def test_hashes_not_plaintext_in_database(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    code = h.last_code(EMAIL)
    rotated = h.refresh(tokens["refresh_token"]).json()

    async def dump(s: AsyncSession) -> str:
        rows = []
        for model in (User, AuthSession, RefreshTokenHistory, EmailVerificationToken):
            for obj in (await s.execute(select(model))).scalars():
                rows.append(str({c: getattr(obj, c) for c in model.__table__.columns.keys()}))
        return "\n".join(rows)

    text = h.db(dump)
    for secret in (PASSWORD, code, tokens["refresh_token"], rotated["refresh_token"]):
        assert secret not in text
    assert "$argon2id$" in text


# ---- logout ---------------------------------------------------------------------------------


def test_logout_invalidates_access_token(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    response = h.client.post("/api/v1/auth/logout", headers=h.bearer(tokens))
    assert response.status_code == 204
    me = h.client.get("/api/v1/users/me", headers=h.bearer(tokens))
    assert me.status_code == 401 and _error(me) == "session_revoked"
    assert _error(h.refresh(tokens["refresh_token"])) == "invalid_refresh_token"


def test_logout_all_revokes_every_session(h: AuthHarness) -> None:
    phone = h.signup(EMAIL, device="Phone")
    tablet = h.login(EMAIL, device="Tablet").json()
    assert h.client.post("/api/v1/auth/logout-all", headers=h.bearer(phone)).status_code == 204
    for tokens in (phone, tablet):
        assert h.client.get("/api/v1/users/me", headers=h.bearer(tokens)).status_code == 401
        assert h.refresh(tokens["refresh_token"]).status_code == 401


# ---- password change and reset ---------------------------------------------------------------


def test_change_password_revokes_other_sessions(h: AuthHarness) -> None:
    current = h.signup(EMAIL, device="Phone")
    other = h.login(EMAIL, device="Laptop").json()
    wrong = h.client.post(
        "/api/v1/auth/change-password",
        headers=h.bearer(current),
        json={"current_password": "not my password", "new_password": "a brand new passphrase"},
    )
    assert wrong.status_code == 400 and _error(wrong) == "invalid_password"
    weak = h.client.post(
        "/api/v1/auth/change-password",
        headers=h.bearer(current),
        json={"current_password": PASSWORD, "new_password": "short"},
    )
    assert weak.status_code == 422
    ok = h.client.post(
        "/api/v1/auth/change-password",
        headers=h.bearer(current),
        json={"current_password": PASSWORD, "new_password": "a brand new passphrase"},
    )
    assert ok.status_code == 200
    assert h.client.get("/api/v1/users/me", headers=h.bearer(current)).status_code == 200
    assert h.client.get("/api/v1/users/me", headers=h.bearer(other)).status_code == 401
    assert h.login(EMAIL).status_code == 401
    assert h.login(EMAIL, password="a brand new passphrase").status_code == 200


def test_reset_password_flow_revokes_all_sessions(h: AuthHarness) -> None:
    tokens = h.signup(EMAIL)
    unknown = h.client.post("/api/v1/auth/forgot-password", json={"email": "ghost@example.com"})
    known = h.client.post("/api/v1/auth/forgot-password", json={"email": EMAIL})
    assert unknown.status_code == known.status_code == 202
    assert unknown.json() == known.json()
    assert h.emails("ghost@example.com") == []
    code = h.last_code(EMAIL, "password_reset")
    body = {"email": EMAIL, "code": code, "new_password": "reset passphrase 123"}
    bad = h.client.post("/api/v1/auth/reset-password", json={**body, "code": "WRONG234"})
    assert _error(bad) == "invalid_code"
    ok = h.client.post("/api/v1/auth/reset-password", json=body)
    assert ok.status_code == 200
    assert h.client.get("/api/v1/users/me", headers=h.bearer(tokens)).status_code == 401
    assert h.refresh(tokens["refresh_token"]).status_code == 401
    assert h.login(EMAIL).status_code == 401
    relogin = h.login(EMAIL, password="reset passphrase 123")
    assert relogin.status_code == 200
    assert relogin.json()["user"]["email_verified"] is True  # code proved mailbox control
    reuse = h.client.post("/api/v1/auth/reset-password", json=body)
    assert _error(reuse) == "invalid_code"


def test_reset_code_unknown_email_same_error(h: AuthHarness) -> None:
    response = h.client.post(
        "/api/v1/auth/reset-password",
        json={"email": "ghost@example.com", "code": "ABCD2345", "new_password": "whatever pass"},
    )
    assert response.status_code == 400 and _error(response) == "invalid_code"


# ---- rate limits ---------------------------------------------------------------------------


def test_rate_limits_login_per_account(h: AuthHarness) -> None:
    h.register(EMAIL)
    statuses = [h.login(EMAIL, password="wrong passphrase").status_code for _ in range(11)]
    assert statuses[:10] == [401] * 10
    assert statuses[10] == 429
    blocked = h.login(EMAIL)  # even the right password waits for the window
    assert blocked.status_code == 429 and _error(blocked) == "rate_limited"
    assert int(blocked.headers["retry-after"]) > 0
    assert h.login("other@example.com").status_code == 401  # other accounts unaffected


def test_rate_limits_register_per_ip(h: AuthHarness) -> None:
    statuses = [h.register(f"user{i}@example.com").status_code for i in range(6)]
    assert statuses == [202] * 5 + [429]


def test_rate_limits_forgot_password_per_account(h: AuthHarness) -> None:
    h.register(EMAIL)
    statuses = [
        h.client.post("/api/v1/auth/forgot-password", json={"email": EMAIL}).status_code
        for _ in range(4)
    ]
    assert statuses == [202, 202, 202, 429]
    assert len(h.emails(EMAIL, "password_reset")) == 3
