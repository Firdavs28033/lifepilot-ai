"""Test harness for identity API tests: in-memory SQLite (aiosqlite), captured email,
in-memory rate limiter. No PostgreSQL or Redis needed (integration tests cover those)."""

from __future__ import annotations

import re
from collections.abc import Awaitable, Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from typing import Any, TypeVar

from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession

from app.infrastructure.database import Base
from app.infrastructure.email import CaptureEmailService
from app.main import create_app
from app.modules.identity import models as _models  # noqa: F401 - registers tables
from app.modules.identity.external import IdentityProvider
from tests.conftest import make_settings, ok_check

PASSWORD = "correct horse battery"  # test-only passphrase
SQLITE_URL = "sqlite+aiosqlite:///:memory:"

T = TypeVar("T")
_CODE = re.compile(r"code is: ([A-Z0-9]{8})")


async def _create_schema(engine: AsyncEngine) -> None:
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)


@dataclass
class AuthHarness:
    app: FastAPI
    client: TestClient
    email: CaptureEmailService

    # ---- database access from sync tests --------------------------------------------

    def db(self, fn: Callable[[AsyncSession], Awaitable[T]]) -> T:
        async def run() -> T:
            async with self.app.state.db_session_factory() as session:
                result = await fn(session)
                await session.commit()
                return result

        return self.client.portal.call(run)  # type: ignore[union-attr]

    # ---- email --------------------------------------------------------------------

    def emails(self, to: str, kind: str | None = None) -> list[Any]:
        return [m for m in self.email.outbox if m.to == to and (kind is None or m.kind == kind)]

    def last_code(self, to: str, kind: str = "verify_email") -> str:
        messages = self.emails(to, kind)
        assert messages, f"no {kind} email captured"
        match = _CODE.search(messages[-1].body)
        assert match
        return match.group(1)

    # ---- API shortcuts ------------------------------------------------------------

    def register(self, email: str, password: str = PASSWORD, **extra: Any) -> Any:
        return self.client.post(
            "/api/v1/auth/register", json={"email": email, "password": password, **extra}
        )

    def login(self, email: str, password: str = PASSWORD, device: str | None = None) -> Any:
        body: dict[str, Any] = {"email": email, "password": password}
        if device is not None:
            body["device_label"] = device
        return self.client.post("/api/v1/auth/login", json=body)

    def signup(self, email: str, device: str | None = None) -> dict[str, Any]:
        """Register and sign in; returns the token response body."""
        assert self.register(email).status_code == 202
        response = self.login(email, device=device)
        assert response.status_code == 200, response.text
        return response.json()

    def refresh(self, refresh_token: str) -> Any:
        return self.client.post("/api/v1/auth/refresh", json={"refresh_token": refresh_token})

    @staticmethod
    def bearer(tokens: dict[str, Any] | str) -> dict[str, str]:
        token = tokens if isinstance(tokens, str) else tokens["access_token"]
        return {"Authorization": f"Bearer {token}"}


@contextmanager
def auth_harness(
    providers: dict[str, IdentityProvider] | None = None,
    telegram: Any = None,
    **overrides: Any,
) -> Iterator[AuthHarness]:
    settings = make_settings(database_url=_secret(SQLITE_URL), **overrides)
    app = create_app(settings)
    app.state.readiness_checks = {"database": ok_check, "redis": ok_check}
    email = CaptureEmailService()
    app.state.email_service = email
    app.state.identity_providers = providers or {}
    if telegram is not None:
        app.state.telegram_auth = telegram
    with TestClient(app, raise_server_exceptions=False) as client:
        client.portal.call(_create_schema, app.state.db_engine)  # type: ignore[union-attr]
        yield AuthHarness(app=app, client=client, email=email)


def _secret(value: str) -> Any:
    from pydantic import SecretStr

    return SecretStr(value)
