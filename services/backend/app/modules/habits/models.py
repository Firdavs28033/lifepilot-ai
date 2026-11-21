"""Habits and their daily records (server copy of the mobile tables)."""

from __future__ import annotations

import uuid
from datetime import date, datetime

from sqlalchemy import (
    CheckConstraint,
    Date,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    UniqueConstraint,
    Uuid,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.infrastructure.database import Base, UTCDateTime
from app.modules.sync.base import SyncedEntity


class Habit(SyncedEntity, Base):
    __tablename__ = "habits"
    __table_args__ = (
        Index("ix_habits_user_id_server_version", "user_id", "server_version"),
        CheckConstraint("length(title) BETWEEN 1 AND 80", name="title_length"),
        CheckConstraint("schedule_mask BETWEEN 1 AND 127", name="schedule_mask_range"),
        CheckConstraint("status IN ('active', 'archived')", name="status_valid"),
    )

    title: Mapped[str] = mapped_column(String(80))
    description: Mapped[str | None] = mapped_column(String(500))
    schedule_mask: Mapped[int] = mapped_column(Integer)
    start_date: Mapped[date] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(10))


class HabitRecord(SyncedEntity, Base):
    __tablename__ = "habit_records"
    __table_args__ = (
        ForeignKeyConstraint(
            ["user_id", "habit_id"],
            ["habits.user_id", "habits.id"],
            ondelete="CASCADE",
            name="fk_habit_records_habit_same_user",
        ),
        # One record per habit and local day (ids are also derived from this pair).
        UniqueConstraint("user_id", "habit_id", "record_date", name="uq_habit_records_day"),
        Index("ix_habit_records_user_id_server_version", "user_id", "server_version"),
        CheckConstraint("status IN ('done', 'missed')", name="status_valid"),
    )

    habit_id: Mapped[uuid.UUID] = mapped_column(Uuid)
    record_date: Mapped[date] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(10))
    recorded_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
