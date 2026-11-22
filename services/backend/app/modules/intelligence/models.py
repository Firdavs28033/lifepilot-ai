"""AI tables (docs/DATABASE_SCHEMA.md §B, revision 0003).

No raw provider payloads, prompts or hidden model reasoning are stored: only the user-visible
messages, validated structured outputs and operational usage metadata.
"""

from __future__ import annotations

import uuid
from datetime import date, datetime
from typing import Any

from sqlalchemy import (
    JSON,
    Boolean,
    CheckConstraint,
    Date,
    ForeignKey,
    Index,
    Integer,
    Numeric,
    String,
    Text,
    UniqueConstraint,
    Uuid,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.infrastructure.database import Base, UTCDateTime, utcnow

DATA_CATEGORIES = ("tasks", "goals", "habits", "preferences", "conversation_history", "memory")
MEMORY_TYPES = (
    "preference",
    "aspiration",
    "working_style",
    "learning_style",
    "challenge",
    "coaching_style",
    "routine",
)
REVIEW_TYPES = ("morning", "midday", "daily", "weekly", "monthly")
# Action registry (docs/AI_ACTION_PROTOCOL.md §1). Only types backed by an existing domain
# service are available; the others are listed so clients can show them as unavailable.
ACTION_TYPES = (
    "create_task",
    "update_task",
    "reschedule_task",
    "update_priority",
    "create_goal",
    "create_milestone",
    "create_habit",
    "create_memory",
)
UNAVAILABLE_ACTION_TYPES = ("create_focus_session",)  # no focus-session domain yet

# Proposal lifecycle (docs/AI_ACTION_PROTOCOL.md §2).
PROPOSAL_STATUSES = (
    "proposed",
    "validated",
    "previewed",
    "executing",
    "executed",
    "rejected",
    "expired",
    "conflict",
    "failed",
)


def _user_fk(ondelete: str = "CASCADE") -> ForeignKey:
    return ForeignKey("users.id", ondelete=ondelete)


class AiPreferences(Base):
    """Consent and AI settings. No row (or ai_enabled=false) = AI off for this user."""

    __tablename__ = "ai_preferences"

    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, _user_fk(), primary_key=True)
    ai_enabled: Mapped[bool] = mapped_column(Boolean, default=False)
    memory_enabled: Mapped[bool] = mapped_column(Boolean, default=False)
    # Subset of DATA_CATEGORIES the user allows the AI to use.
    permitted_categories: Mapped[list[str]] = mapped_column(JSON, default=list)
    coaching_style: Mapped[str] = mapped_column(String(20), default="balanced")
    preferred_language: Mapped[str | None] = mapped_column(String(10))
    # {"morning": "07:30", "midday": "13:00", "daily": "21:00"} — used for scheduling later.
    review_times: Mapped[dict[str, str]] = mapped_column(JSON, default=dict)
    consent_version: Mapped[str | None] = mapped_column(String(20))
    consented_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow, onupdate=utcnow)

    __table_args__ = (
        CheckConstraint(
            "coaching_style IN ('gentle', 'balanced', 'direct')", name="coaching_style_valid"
        ),
    )


class AiConversation(Base):
    __tablename__ = "ai_conversations"
    __table_args__ = (Index("ix_ai_conversations_user_id_updated_at", "user_id", "updated_at"),)

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, _user_fk())
    title: Mapped[str] = mapped_column(String(120))
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    archived_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class AiMessage(Base):
    __tablename__ = "ai_messages"
    __table_args__ = (
        Index("ix_ai_messages_conversation_id_created_at", "conversation_id", "created_at"),
        CheckConstraint("role IN ('user', 'assistant')", name="role_valid"),
        CheckConstraint("status IN ('complete', 'failed', 'safety')", name="status_valid"),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    conversation_id: Mapped[uuid.UUID] = mapped_column(
        Uuid, ForeignKey("ai_conversations.id", ondelete="CASCADE")
    )
    # Denormalized owner so every query can be scoped by user directly.
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, _user_fk(), index=True)
    role: Mapped[str] = mapped_column(String(10))
    content: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(10), default="complete")
    model: Mapped[str | None] = mapped_column(String(80))
    provider_reference: Mapped[str | None] = mapped_column(String(120))
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)


class AiMemory(Base):
    __tablename__ = "ai_memories"
    __table_args__ = (
        Index("ix_ai_memories_user_id", "user_id"),
        CheckConstraint(
            "memory_type IN ('preference', 'aspiration', 'working_style', 'learning_style', "
            "'challenge', 'coaching_style', 'routine')",
            name="memory_type_valid",
        ),
        CheckConstraint("source IN ('user', 'ai_proposal')", name="source_valid"),
        CheckConstraint("confidence IN ('stated', 'inferred')", name="confidence_valid"),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, _user_fk())
    memory_type: Mapped[str] = mapped_column(String(20))
    content: Mapped[str] = mapped_column(String(500))
    source: Mapped[str] = mapped_column(String(12))
    # e.g. "conversation:<id>" — where the memory came from (no content copy).
    source_reference: Mapped[str | None] = mapped_column(String(80))
    confidence: Mapped[str] = mapped_column(String(10), default="stated")
    user_confirmed: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    expires_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class AiReview(Base):
    __tablename__ = "ai_reviews"
    __table_args__ = (
        Index("ix_ai_reviews_user_id_type_period", "user_id", "review_type", "period_start"),
        CheckConstraint(
            "review_type IN ('morning', 'midday', 'daily', 'weekly', 'monthly')",
            name="review_type_valid",
        ),
        CheckConstraint(
            "generation_status IN ('generated', 'deterministic_only', 'failed')",
            name="generation_status_valid",
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, _user_fk())
    review_type: Mapped[str] = mapped_column(String(10))
    period_start: Mapped[date] = mapped_column(Date)
    period_end: Mapped[date] = mapped_column(Date)
    timezone: Mapped[str] = mapped_column(String(64))
    language: Mapped[str] = mapped_column(String(10))
    # Produced by trusted application code (analytics), never by the model.
    analytics_snapshot: Mapped[dict[str, Any]] = mapped_column(JSON)
    snapshot_hash: Mapped[str] = mapped_column(String(64))
    # Validated structured output (summary, sections, recommendations…); null when failed.
    content: Mapped[dict[str, Any] | None] = mapped_column(JSON)
    prompt_version: Mapped[str] = mapped_column(String(20))
    generation_status: Mapped[str] = mapped_column(String(20))
    model: Mapped[str | None] = mapped_column(String(80))
    reflection: Mapped[str | None] = mapped_column(String(2000))
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)


class AiActionProposal(Base):
    __tablename__ = "ai_action_proposals"
    __table_args__ = (
        Index("ix_ai_action_proposals_user_id_status", "user_id", "status"),
        CheckConstraint(
            "status IN ('proposed', 'validated', 'previewed', 'executing', 'executed', "
            "'rejected', 'expired', 'conflict', 'failed')",
            name="status_valid",
        ),
        UniqueConstraint("user_id", "idempotency_key"),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, _user_fk())
    conversation_id: Mapped[uuid.UUID | None] = mapped_column(
        Uuid, ForeignKey("ai_conversations.id", ondelete="SET NULL")
    )
    review_id: Mapped[uuid.UUID | None] = mapped_column(
        Uuid, ForeignKey("ai_reviews.id", ondelete="SET NULL")
    )
    action_type: Mapped[str] = mapped_column(String(20))
    # Validated, typed payload (see schemas.ActionPayload); includes base versions for edits.
    payload: Mapped[dict[str, Any]] = mapped_column(JSON)
    # What the model first suggested (kept when the user edits, for outcome tracking).
    original_payload: Mapped[dict[str, Any] | None] = mapped_column(JSON)
    summary: Mapped[str] = mapped_column(String(300))
    explanation: Mapped[str | None] = mapped_column(String(500))
    evidence: Mapped[list[str] | None] = mapped_column(JSON)
    status: Mapped[str] = mapped_column(String(10), default="proposed")
    # Every edit increments the revision; confirmation must name the validated revision.
    revision: Mapped[int] = mapped_column(Integer, default=1)
    validated_revision: Mapped[int | None] = mapped_column(Integer)
    # Last validation outcome: issues, alternatives and the entity's current values.
    validation: Mapped[dict[str, Any] | None] = mapped_column(JSON)
    edited: Mapped[bool] = mapped_column(Boolean, default=False)
    idempotency_key: Mapped[str | None] = mapped_column(String(64))
    result: Mapped[dict[str, Any] | None] = mapped_column(JSON)
    # How to reverse an executed action (entity versions after execution + previous data).
    undo: Mapped[list[dict[str, Any]] | None] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    decided_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    executed_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    undone_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class AiUsageEvent(Base):
    """Operational usage record. No content. Kept (anonymised) after account deletion for
    budget accounting."""

    __tablename__ = "ai_usage_events"
    __table_args__ = (
        Index("ix_ai_usage_events_user_id_created_at", "user_id", "created_at"),
        Index("ix_ai_usage_events_created_at", "created_at"),
    )

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, _user_fk("SET NULL"))
    provider: Mapped[str] = mapped_column(String(20))
    model: Mapped[str] = mapped_column(String(80))
    feature: Mapped[str] = mapped_column(String(20))
    input_tokens: Mapped[int] = mapped_column(Integer, default=0)
    output_tokens: Mapped[int] = mapped_column(Integer, default=0)
    estimated_cost: Mapped[float | None] = mapped_column(Numeric(12, 6))
    currency: Mapped[str] = mapped_column(String(3), default="USD")
    request_status: Mapped[str] = mapped_column(String(20))
    latency_ms: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
