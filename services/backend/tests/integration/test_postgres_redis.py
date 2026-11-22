"""Integration tests against real PostgreSQL and Redis (docker compose).

Skipped unless both URLs are provided; the database name must end in ``_integration`` so
these tests can never truncate a development or production database:

    LIFEPILOT_INTEGRATION_DATABASE_URL=postgresql+asyncpg://.../lifepilot_integration
    LIFEPILOT_INTEGRATION_REDIS_URL=redis://:...@127.0.0.1:6379/15
    alembic upgrade head   (with DATABASE_URL pointing at the integration database)
    pytest -m integration
"""

from __future__ import annotations

import asyncio
import os
import uuid
from collections.abc import AsyncIterator, Iterator
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from pydantic import SecretStr
from sqlalchemy import inspect, select, text
from sqlalchemy.engine.url import make_url
from sqlalchemy.ext.asyncio import AsyncEngine

from app.core.rate_limit import RedisRateLimiter
from app.core.security import AccessTokenService
from app.infrastructure.cache import create_redis
from app.infrastructure.database import create_engine, create_session_factory
from app.infrastructure.email import CaptureEmailService
from app.main import create_app
from app.modules.identity import errors
from app.modules.identity.models import (
    AuthSession,
    ExternalAuthTransaction,
    ExternalIdentity,
    SecurityAuditEvent,
    User,
)
from app.modules.identity.service import IdentityService
from app.modules.identity.telegram import s256
from tests.auth_harness import PASSWORD
from tests.conftest import make_settings, ok_check

DB_URL = os.environ.get("LIFEPILOT_INTEGRATION_DATABASE_URL", "")
REDIS_URL = os.environ.get("LIFEPILOT_INTEGRATION_REDIS_URL", "")

pytestmark = [
    pytest.mark.integration,
    pytest.mark.skipif(not (DB_URL and REDIS_URL), reason="integration URLs not set"),
]

TABLES = (
    "external_auth_transactions",
    "security_audit_events",
    "auth_refresh_token_history",
    "auth_sessions",
    "email_verification_tokens",
    "password_reset_tokens",
    "external_identities",
    "user_profiles",
    "users",
)


def _settings():
    assert (make_url(DB_URL).database or "").endswith("_integration"), "refusing non-test DB"
    assert REDIS_URL.rstrip("/").endswith("/15"), "integration Redis must use database 15"
    return make_settings(
        database_url=SecretStr(DB_URL),
        redis_url=SecretStr(REDIS_URL),
        rate_limit_backend="redis",
    )


async def _truncate(engine: AsyncEngine) -> None:
    async with engine.begin() as conn:
        await conn.execute(text(f"TRUNCATE {', '.join(TABLES)} CASCADE"))


@pytest.fixture
async def engine() -> AsyncIterator[AsyncEngine]:
    eng = create_engine(_settings().database_url.get_secret_value())
    await _truncate(eng)
    yield eng
    await eng.dispose()


async def test_migrated_schema_matches_models(engine: AsyncEngine) -> None:
    async with engine.connect() as conn:
        tables = await conn.run_sync(lambda c: set(inspect(c).get_table_names()))
        version = (await conn.execute(text("SELECT version_num FROM alembic_version"))).scalar()
        column = await conn.run_sync(
            lambda c: {col["name"]: col for col in inspect(c).get_columns("auth_sessions")}
        )
    assert set(TABLES) <= tables
    # identity, life data + sync, AI (0003), AI actions (0004), Telegram identity (0005)
    assert version == "0005"
    assert "TIMESTAMP" in str(column["expires_at"]["type"]).upper()
    assert column["expires_at"]["type"].timezone is True


async def test_concurrent_refresh_postgres_serialises(engine: AsyncEngine) -> None:
    """Two simultaneous refreshes of one token: exactly one rotates, the other gets 409."""
    settings = _settings()
    factory = create_session_factory(engine)
    tokens = AccessTokenService(settings)

    def service(session) -> IdentityService:
        return IdentityService(session, settings, tokens, CaptureEmailService(), {})

    async with factory() as s:
        await service(s).register("race@example.com", PASSWORD, None, None)
    async with factory() as s:
        pair = await service(s).login("race@example.com", PASSWORD, "Phone")

    async def attempt() -> str:
        async with factory() as s:
            try:
                await service(s).refresh(pair.refresh_token)
                return "ok"
            except errors.RefreshConflictError:
                return "conflict"

    results = sorted(await asyncio.gather(attempt(), attempt(), attempt()))
    assert results == ["conflict", "conflict", "ok"]
    async with factory() as s:
        session = (await s.execute(select(AuthSession))).scalar_one()
        assert session.revoked_at is None  # a race is not treated as theft


class _NoTelegram:
    """Only the handoff step runs here; Telegram itself is never contacted."""

    async def authorization_url(self, **_: str) -> str:
        raise AssertionError

    async def exchange_code(self, code: str, code_verifier: str) -> str:
        raise AssertionError

    async def verify_id_token(self, id_token: str, nonce: str) -> object:
        raise AssertionError


async def test_telegram_handoff_is_single_use_under_concurrency(engine: AsyncEngine) -> None:
    """Simultaneous completions of one authorized Telegram attempt: exactly one session and one
    email-less account; the provider CHECK constraint accepts 'telegram' (migration 0005)."""
    settings = _settings()
    factory = create_session_factory(engine)
    tokens = AccessTokenService(settings)
    verifier = "integration-verifier-" + "v" * 30
    handoff = "integration-handoff-" + "h" * 30

    def service(session) -> IdentityService:
        return IdentityService(session, settings, tokens, CaptureEmailService(), {}, _NoTelegram())

    async with factory() as s:
        svc = service(s)
        transaction = ExternalAuthTransaction(
            provider="telegram",
            purpose="login",
            state_hash=svc._hash("integration-state"),
            app_challenge=s256(verifier),
            handoff_hash=svc._hash(handoff),
            status="authorized",
            provider_subject="tg-integration-subject",
            profile_name="Integration",
            expires_at=datetime.now(UTC) + timedelta(minutes=2),
        )
        s.add(transaction)
        await s.commit()
        transaction_id = transaction.id

    async def attempt() -> str:
        async with factory() as s:
            try:
                await service(s).telegram_complete(transaction_id, handoff, verifier)
                return "ok"
            except errors.AuthTransactionInvalidError:
                return "invalid"

    assert sorted(await asyncio.gather(attempt(), attempt(), attempt())) == [
        "invalid",
        "invalid",
        "ok",
    ]
    async with factory() as s:
        users = list((await s.execute(select(User))).scalars())
        assert len(users) == 1 and users[0].email is None and users[0].normalized_email is None
        identity = (await s.execute(select(ExternalIdentity))).scalar_one()
        assert identity.provider == "telegram"
        assert len(list((await s.execute(select(AuthSession))).scalars())) == 1


async def test_utc_timestamps_roundtrip(engine: AsyncEngine) -> None:
    factory = create_session_factory(engine)
    moment = datetime(2026, 1, 2, 3, 4, 5, tzinfo=UTC)
    async with factory() as s:
        s.add(SecurityAuditEvent(event_type="test_event", created_at=moment))
        await s.commit()
    async with factory() as s:
        stored = (await s.execute(select(SecurityAuditEvent.created_at))).scalar_one()
    assert stored == moment and stored.tzinfo is not None


async def test_redis_rate_limiter_counts_and_expires() -> None:
    redis = create_redis(REDIS_URL, timeout=2)
    try:
        limiter = RedisRateLimiter(redis)
        key = f"itest:{uuid.uuid4().hex}"
        assert (await limiter.hit(key, 60))[0] == 1
        count, ttl = await limiter.hit(key, 60)
        assert count == 2 and 0 < ttl <= 60
        short = f"itest:{uuid.uuid4().hex}"
        await limiter.hit(short, 1)
        await asyncio.sleep(1.5)
        assert (await limiter.hit(short, 1))[0] == 1  # window expired on its own
        assert await redis.ttl(f"rl:{key}") > 0  # never a permanent lockout key
    finally:
        await redis.aclose()


async def _reset_rate_limits(redis) -> None:
    """Rate-limit windows outlive a test run; each test starts with fresh counters.
    Only ``rl:*`` keys in the dedicated integration Redis database are removed."""
    async for key in redis.scan_iter(match="rl:*"):
        await redis.delete(key)


@pytest.fixture
def api() -> Iterator[tuple[TestClient, CaptureEmailService]]:
    app = create_app(_settings())
    app.state.readiness_checks = {"database": ok_check, "redis": ok_check}
    outbox = CaptureEmailService()
    app.state.email_service = outbox
    app.state.identity_providers = {}
    with TestClient(app, raise_server_exceptions=False) as client:
        client.portal.call(_truncate, app.state.db_engine)  # type: ignore[union-attr]
        client.portal.call(_reset_rate_limits, app.state.redis)  # type: ignore[union-attr]
        yield client, outbox


def test_full_account_lifecycle_on_postgres(api) -> None:
    client, outbox = api
    email = f"life-{uuid.uuid4().hex[:8]}@example.com"
    assert (
        client.post("/api/v1/auth/register", json={"email": email, "password": PASSWORD})
    ).status_code == 202
    login = client.post("/api/v1/auth/login", json={"email": email, "password": PASSWORD}).json()
    code = outbox.outbox[-1].body.split("code is: ")[1][:8]
    verify = client.post("/api/v1/auth/verify-email", json={"email": email, "code": code})
    assert verify.status_code == 200
    rotated = client.post(
        "/api/v1/auth/refresh", json={"refresh_token": login["refresh_token"]}
    ).json()
    auth = {"Authorization": f"Bearer {rotated['access_token']}"}
    me = client.get("/api/v1/users/me", headers=auth).json()
    assert me["email_verified"] is True
    assert client.get("/api/v1/users/me/export", headers=auth).status_code == 200
    deleted = client.request(
        "DELETE", "/api/v1/users/me", headers=auth, json={"password": PASSWORD}
    )
    assert deleted.status_code == 204
    assert client.get("/api/v1/users/me", headers=auth).status_code == 401


def test_redis_backed_login_rate_limit(api) -> None:
    client, _ = api
    email = f"rl-{uuid.uuid4().hex[:8]}@example.com"
    statuses = [
        client.post(
            "/api/v1/auth/login", json={"email": email, "password": "wrong passphrase"}
        ).status_code
        for _ in range(11)
    ]
    assert statuses[-1] == 429 and statuses[:10] == [401] * 10


def test_session_expiry_is_absolute(api) -> None:
    client, _ = api
    email = f"exp-{uuid.uuid4().hex[:8]}@example.com"
    client.post("/api/v1/auth/register", json={"email": email, "password": PASSWORD})
    login = client.post("/api/v1/auth/login", json={"email": email, "password": PASSWORD}).json()
    expires = datetime.fromisoformat(login["refresh_expires_at"])
    assert timedelta(days=29, hours=23) < expires - datetime.now(UTC) <= timedelta(days=30)
