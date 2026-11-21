"""Shared test fixtures.

Unit/API tests never need a running PostgreSQL or Redis: readiness checks are
replaced with in-memory fakes. Connection-failure behaviour against real
(closed) sockets is covered in ``test_infrastructure.py``.
"""

from __future__ import annotations

from collections.abc import Awaitable, Callable, Iterator

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from pydantic import SecretStr

from app.core.config import Environment, Settings
from app.main import create_app

ReadinessCheck = Callable[[], Awaitable[None]]

# Obviously fake, test-only key material (>= 32 bytes each). Never used outside tests.
TEST_SIGNING_KEYS = "test-k1:" + "t" * 48 + ",test-k0:" + "o" * 48
TEST_TOKEN_HASH_KEY = "h" * 48


async def ok_check() -> None:
    return None


async def failing_check() -> None:
    raise ConnectionError("postgresql://user:SUPER_SECRET@db.internal:5432/x unreachable")


def make_settings(**overrides: object) -> Settings:
    values: dict[str, object] = {
        "app_env": Environment.TEST,
        "app_name": "LifePilot AI",
        "app_version": "0.1.0-test",
        "database_url": SecretStr("postgresql+asyncpg://u:p@127.0.0.1:1/test"),
        "redis_url": SecretStr("redis://127.0.0.1:1/0"),
        "readiness_timeout_seconds": 0.5,
        "jwt_signing_keys": SecretStr(TEST_SIGNING_KEYS),
        "jwt_active_kid": "test-k1",
        "token_hash_key": SecretStr(TEST_TOKEN_HASH_KEY),
        "email_transport": "capture",
        "rate_limit_backend": "memory",
    }
    values.update(overrides)
    return Settings(_env_file=None, **values)  # type: ignore[arg-type]


@pytest.fixture
def settings() -> Settings:
    return make_settings()


def build_client(
    settings: Settings, checks: dict[str, ReadinessCheck] | None = None
) -> tuple[FastAPI, TestClient]:
    app = create_app(settings)
    app.state.readiness_checks = (
        checks
        if checks is not None
        else {
            "database": ok_check,
            "redis": ok_check,
        }
    )
    return app, TestClient(app, raise_server_exceptions=False)


@pytest.fixture
def client(settings: Settings) -> Iterator[TestClient]:
    _, test_client = build_client(settings)
    with test_client as c:
        yield c
