"""Task snapshot validation and the sync handler (rules mirror the mobile schema)."""

from __future__ import annotations

from datetime import date, datetime
from typing import Literal

from pydantic import Field, field_validator, model_validator

from app.modules.planner.models import Task
from app.modules.sync.base import EntityData, EntityHandler, clean_title


class TaskData(EntityData):
    title: str = Field(max_length=120)
    description: str | None = Field(default=None, max_length=1000)
    notes: str | None = Field(default=None, max_length=1000)
    scheduled_date: date
    start_minute: int = Field(ge=0, le=1439)
    end_minute: int | None = Field(default=None, ge=1, le=1439)
    priority: Literal["low", "medium", "high"]
    category: Literal["work", "personal", "health", "learning", "home", "other"]
    status: Literal["open", "completed"]
    completed_at: datetime | None = None

    _title = field_validator("title")(clean_title)

    @model_validator(mode="after")
    def _consistent(self) -> TaskData:
        if self.end_minute is not None and self.end_minute <= self.start_minute:
            raise ValueError("end_minute must be after start_minute")
        if (self.status == "completed") != (self.completed_at is not None):
            raise ValueError("completed_at must be set exactly when completed")
        return self


TASK_HANDLER = EntityHandler(
    entity_type="task",
    model=Task,
    schema=TaskData,
    semantic_fields=(
        "title",
        "description",
        "notes",
        "scheduled_date",
        "start_minute",
        "end_minute",
        "priority",
        "category",
        "status",
    ),
)
