"""Exercise the real PostgreSQL/Redis client code against an unreachable port.

These verify that connection failures surface as exceptions within a bounded
time (so readiness reports "unavailable"), without needing running services.
"""

from __future__ import annotations

import asyncio
import socket

import pytest

from app.infrastructure.cache import create_redis, ping_redis
from app.infrastructure.database import Base, create_engine, ping_database


def _closed_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


async def test_ping_database_fails_fast_when_unreachable() -> None:
    engine = create_engine(
        f"postgresql+asyncpg://u:p@127.0.0.1:{_closed_port()}/db", connect_timeout=1.0
    )
    try:
        with pytest.raises(Exception):  # noqa: B017 - any connection error is acceptable
            await asyncio.wait_for(ping_database(engine), timeout=3)
    finally:
        await engine.dispose()


async def test_ping_redis_fails_fast_when_unreachable() -> None:
    client = create_redis(f"redis://127.0.0.1:{_closed_port()}/0", timeout=1.0)
    try:
        with pytest.raises(Exception):  # noqa: B017
            await asyncio.wait_for(ping_redis(client), timeout=3)
    finally:
        await client.aclose()


def test_metadata_has_naming_convention_and_expected_tables() -> None:
    import app.modules.intelligence.service  # noqa: F401 - registers every model

    assert Base.metadata.naming_convention["pk"] == "pk_%(table_name)s"
    # Identity (04) + life data and sync (05) + AI (06) tables, nothing else.
    assert set(Base.metadata.tables) == {
        "tasks",
        "goals",
        "goal_milestones",
        "habits",
        "habit_records",
        "sync_user_state",
        "sync_operations",
        "ai_preferences",
        "ai_conversations",
        "ai_messages",
        "ai_memories",
        "ai_reviews",
        "ai_action_proposals",
        "ai_usage_events",
        "users",
        "user_profiles",
        "auth_sessions",
        "auth_refresh_token_history",
        "external_identities",
        "external_auth_transactions",
        "email_verification_tokens",
        "password_reset_tokens",
        "security_audit_events",
    }
