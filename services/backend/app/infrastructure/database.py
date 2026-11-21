"""Async SQLAlchemy engine, session factory and declarative base.

The engine is created lazily: no connection is opened until first use, so the
application (and the liveness probe) start even when PostgreSQL is down.
"""

from __future__ import annotations

from collections.abc import AsyncIterator

from sqlalchemy import MetaData, text
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase

# Deterministic constraint names make Alembic autogenerate diffs stable.
NAMING_CONVENTION = {
    "ix": "ix_%(column_0_label)s",
    "uq": "uq_%(table_name)s_%(column_0_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
    "fk": "fk_%(table_name)s_%(column_0_name)s_%(referred_table_name)s",
    "pk": "pk_%(table_name)s",
}


class Base(DeclarativeBase):
    """Declarative base for all ORM models (none exist in Phase 01)."""

    metadata = MetaData(naming_convention=NAMING_CONVENTION)


def create_engine(database_url: str, *, connect_timeout: float = 5.0) -> AsyncEngine:
    return create_async_engine(
        database_url,
        pool_pre_ping=True,
        pool_size=5,
        max_overflow=10,
        connect_args={"timeout": connect_timeout},
    )


def create_session_factory(engine: AsyncEngine) -> async_sessionmaker[AsyncSession]:
    return async_sessionmaker(engine, expire_on_commit=False)


async def session_scope(
    factory: async_sessionmaker[AsyncSession],
) -> AsyncIterator[AsyncSession]:
    """Yield a session for one unit of work (used as a FastAPI dependency later)."""
    async with factory() as session:
        yield session


async def ping_database(engine: AsyncEngine) -> None:
    """Raise if the database is unreachable. Caller applies the timeout."""
    async with engine.connect() as conn:
        await conn.execute(text("SELECT 1"))
