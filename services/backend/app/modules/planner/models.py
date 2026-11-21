"""Planner tasks (server copy of the mobile `tasks` table, docs/DATABASE_SCHEMA.md §B)."""

from __future__ import annotations

from datetime import date, datetime

from sqlalchemy import CheckConstraint, Date, Index, Integer, String
from sqlalchemy.orm import Mapped, mapped_column

from app.infrastructure.database import Base, UTCDateTime
from app.modules.sync.base import SyncedEntity


class Task(SyncedEntity, Base):
    __tablename__ = "tasks"
    __table_args__ = (
        Index("ix_tasks_user_id_server_version", "user_id", "server_version"),
        CheckConstraint("length(title) BETWEEN 1 AND 120", name="title_length"),
        CheckConstraint("start_minute BETWEEN 0 AND 1439", name="start_minute_range"),
        CheckConstraint(
            "end_minute IS NULL OR (end_minute > start_minute AND end_minute <= 1439)",
            name="end_minute_range",
        ),
        CheckConstraint("priority IN ('low', 'medium', 'high')", name="priority_valid"),
        CheckConstraint(
            "category IN ('work', 'personal', 'health', 'learning', 'home', 'other')",
            name="category_valid",
        ),
        CheckConstraint("status IN ('open', 'completed')", name="status_valid"),
        CheckConstraint(
            "(status = 'completed') = (completed_at IS NOT NULL)", name="completed_consistent"
        ),
    )

    title: Mapped[str] = mapped_column(String(120))
    description: Mapped[str | None] = mapped_column(String(1000))
    notes: Mapped[str | None] = mapped_column(String(1000))
    scheduled_date: Mapped[date] = mapped_column(Date)
    start_minute: Mapped[int] = mapped_column(Integer)
    end_minute: Mapped[int | None] = mapped_column(Integer)
    priority: Mapped[str] = mapped_column(String(10))
    category: Mapped[str] = mapped_column(String(20))
    status: Mapped[str] = mapped_column(String(10))
    completed_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
