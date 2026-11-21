"""Shared building blocks for synchronized life-data entities (docs/SYNC_ARCHITECTURE.md).

Every synchronized row is owned by one user: the primary key is ``(user_id, id)`` so ids
created offline on different accounts can never collide, and child tables reference their
parent through ``(user_id, parent_id)`` so cross-account relationships are impossible.
"""

from __future__ import annotations

import uuid
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import date, datetime
from typing import Any

from pydantic import BaseModel, ConfigDict
from sqlalchemy import BigInteger, ForeignKey, Uuid
from sqlalchemy.orm import Mapped, mapped_column

from app.infrastructure.database import UTCDateTime, utcnow


class SyncedEntity:
    """Mixin: ownership + synchronization metadata."""

    user_id: Mapped[uuid.UUID] = mapped_column(
        Uuid, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True)
    # Revision from the user's monotonic counter (sync_user_state.last_revision).
    server_version: Mapped[int] = mapped_column(BigInteger)
    deleted_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    # Server clock (metadata only; never used for conflict decisions).
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    # Device clock, as reported (informational, shown in exports).
    client_created_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    client_updated_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


def clean_title(value: str) -> str:
    """Titles are trimmed and must not be blank (same rule as the mobile schema)."""
    value = value.strip()
    if not value:
        raise ValueError("title must not be blank")
    return value


class EntityData(BaseModel):
    """Base for per-entity snapshot schemas: unknown fields are rejected."""

    model_config = ConfigDict(extra="forbid", str_max_length=2000)

    created_at: datetime | None = None
    updated_at: datetime | None = None


# Snapshot fields stored in differently named columns.
_COLUMN_FOR_FIELD = {"created_at": "client_created_at", "updated_at": "client_updated_at"}


def _jsonable(value: Any) -> Any:
    if isinstance(value, datetime | date):
        return value.isoformat()
    if isinstance(value, uuid.UUID):
        return str(value)
    return value


@dataclass(frozen=True)
class ParentRef:
    entity_type: str
    field: str  # child column holding the parent id, e.g. "goal_id"


@dataclass(frozen=True)
class EntityHandler:
    """How the sync service stores one entity type. Domain modules create these; the sync
    module never imports their ORM models directly."""

    entity_type: str
    model: type[Any]
    schema: type[EntityData]
    # Fields whose difference is a real conflict (instants are excluded: two devices
    # completing the same task at different times is not a conflict).
    semantic_fields: tuple[str, ...]
    parent: ParentRef | None = None
    # Child (entity_type, parent field) pairs tombstoned together with this entity.
    children: tuple[ParentRef, ...] = ()
    # Optional extra id rule (habit records: id derived from habit + date).
    id_check: Callable[[uuid.UUID, EntityData], bool] | None = None
    fields: tuple[str, ...] = field(default=())

    def all_fields(self) -> tuple[str, ...]:
        return self.fields or tuple(self.schema.model_fields)

    def write(self, row: Any, data: EntityData) -> None:
        for name in self.all_fields():
            setattr(row, _COLUMN_FOR_FIELD.get(name, name), getattr(data, name))

    def same(self, row: Any, data: EntityData) -> bool:
        return all(getattr(row, f) == getattr(data, f) for f in self.semantic_fields)

    def to_data(self, row: Any) -> dict[str, Any]:
        return {
            name: _jsonable(getattr(row, _COLUMN_FOR_FIELD.get(name, name)))
            for name in self.all_fields()
        }
