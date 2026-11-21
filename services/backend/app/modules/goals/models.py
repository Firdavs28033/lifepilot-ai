"""Goals and milestones (server copy of the mobile tables)."""

from __future__ import annotations

import uuid
from datetime import date, datetime

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    Uuid,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.infrastructure.database import Base, UTCDateTime
from app.modules.sync.base import SyncedEntity


class Goal(SyncedEntity, Base):
    __tablename__ = "goals"
    __table_args__ = (
        Index("ix_goals_user_id_server_version", "user_id", "server_version"),
        CheckConstraint("length(title) BETWEEN 1 AND 120", name="title_length"),
        CheckConstraint(
            "category IN ('career', 'education', 'health', 'finance', 'relationships', "
            "'personal_growth', 'other')",
            name="category_valid",
        ),
        CheckConstraint("status IN ('active', 'completed')", name="status_valid"),
        CheckConstraint(
            "(status = 'completed') = (completed_at IS NOT NULL)", name="completed_consistent"
        ),
    )

    title: Mapped[str] = mapped_column(String(120))
    description: Mapped[str | None] = mapped_column(String(1000))
    category: Mapped[str] = mapped_column(String(20))
    target_date: Mapped[date | None] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(10))
    completed_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class GoalMilestone(SyncedEntity, Base):
    __tablename__ = "goal_milestones"
    __table_args__ = (
        # Same owner as the parent goal, enforced by the database.
        ForeignKeyConstraint(
            ["user_id", "goal_id"],
            ["goals.user_id", "goals.id"],
            ondelete="CASCADE",
            name="fk_goal_milestones_goal_same_user",
        ),
        Index("ix_goal_milestones_user_id_server_version", "user_id", "server_version"),
        Index("ix_goal_milestones_user_id_goal_id", "user_id", "goal_id"),
        CheckConstraint("length(title) BETWEEN 1 AND 120", name="title_length"),
        CheckConstraint("sort_order >= 0", name="sort_order_positive"),
        CheckConstraint("is_done = (completed_at IS NOT NULL)", name="done_consistent"),
    )

    goal_id: Mapped[uuid.UUID] = mapped_column(Uuid)
    title: Mapped[str] = mapped_column(String(120))
    is_done: Mapped[bool] = mapped_column(Boolean)
    completed_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    sort_order: Mapped[int] = mapped_column(Integer)
