"""Goal and milestone snapshot validation and sync handlers."""

from __future__ import annotations

import uuid
from datetime import date, datetime
from typing import Literal

from pydantic import Field, field_validator, model_validator

from app.modules.goals.models import Goal, GoalMilestone
from app.modules.sync.base import EntityData, EntityHandler, ParentRef, clean_title


class GoalData(EntityData):
    title: str = Field(max_length=120)
    description: str | None = Field(default=None, max_length=1000)
    category: Literal[
        "career", "education", "health", "finance", "relationships", "personal_growth", "other"
    ]
    target_date: date | None = None
    status: Literal["active", "completed"]
    completed_at: datetime | None = None

    _title = field_validator("title")(clean_title)

    @model_validator(mode="after")
    def _consistent(self) -> GoalData:
        if (self.status == "completed") != (self.completed_at is not None):
            raise ValueError("completed_at must be set exactly when completed")
        return self


class MilestoneData(EntityData):
    goal_id: uuid.UUID
    title: str = Field(max_length=120)
    is_done: bool
    completed_at: datetime | None = None
    sort_order: int = Field(ge=0, le=10_000)

    _title = field_validator("title")(clean_title)

    @model_validator(mode="after")
    def _consistent(self) -> MilestoneData:
        if self.is_done != (self.completed_at is not None):
            raise ValueError("completed_at must be set exactly when done")
        return self


GOAL_HANDLER = EntityHandler(
    entity_type="goal",
    model=Goal,
    schema=GoalData,
    semantic_fields=("title", "description", "category", "target_date", "status"),
    children=(ParentRef("milestone", "goal_id"),),
)

MILESTONE_HANDLER = EntityHandler(
    entity_type="milestone",
    model=GoalMilestone,
    schema=MilestoneData,
    semantic_fields=("goal_id", "title", "is_done", "sort_order"),
    parent=ParentRef("goal", "goal_id"),
)
