"""Habit and habit-record snapshot validation and sync handlers."""

from __future__ import annotations

import uuid
from datetime import date, datetime
from typing import Literal

from pydantic import Field, field_validator

from app.modules.habits.models import Habit, HabitRecord
from app.modules.sync.base import EntityData, EntityHandler, ParentRef, clean_title

# Shared with the mobile app (docs/SYNC_PROTOCOL.md §4).
HABIT_RECORD_NAMESPACE = uuid.UUID("6f1c2c1e-6a35-4d8a-9a1f-6f0d7f3b9a10")


def habit_record_id(habit_id: uuid.UUID, record_date: date) -> uuid.UUID:
    """One entity per habit and day on every device."""
    return uuid.uuid5(HABIT_RECORD_NAMESPACE, f"{habit_id}:{record_date.isoformat()}")


class HabitData(EntityData):
    title: str = Field(max_length=80)
    description: str | None = Field(default=None, max_length=500)
    schedule_mask: int = Field(ge=1, le=127)
    start_date: date
    status: Literal["active", "archived"]

    _title = field_validator("title")(clean_title)


class HabitRecordData(EntityData):
    habit_id: uuid.UUID
    record_date: date
    status: Literal["done", "missed"]
    recorded_at: datetime | None = None


def _record_id_matches(entity_id: uuid.UUID, data: EntityData) -> bool:
    assert isinstance(data, HabitRecordData)  # noqa: S101 - handler-specific schema
    return entity_id == habit_record_id(data.habit_id, data.record_date)


HABIT_HANDLER = EntityHandler(
    entity_type="habit",
    model=Habit,
    schema=HabitData,
    semantic_fields=("title", "description", "schedule_mask", "start_date", "status"),
    children=(ParentRef("habit_record", "habit_id"),),
)

HABIT_RECORD_HANDLER = EntityHandler(
    entity_type="habit_record",
    model=HabitRecord,
    schema=HabitRecordData,
    semantic_fields=("habit_id", "record_date", "status"),
    parent=ParentRef("habit", "habit_id"),
    id_check=_record_id_matches,
)
