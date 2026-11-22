"""Schemas: API envelopes, structured model outputs and typed action payloads.

Model output is never trusted: it is parsed into these models (unknown fields rejected,
lengths capped), and action payloads are validated again per action type before a proposal
is stored. Action payloads travel as a JSON *string* in the model schema so that validation
does not depend on a provider's JSON-schema dialect.
"""

from __future__ import annotations

import uuid
from datetime import date, datetime
from datetime import date as DateType  # for fields named "date"
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.modules.intelligence.models import DATA_CATEGORIES, MEMORY_TYPES
from app.modules.sync.base import clean_title

Language = Literal["en", "uz", "ru"]
ReviewType = Literal["morning", "midday", "daily", "weekly", "monthly"]
Category = Literal["tasks", "goals", "habits", "preferences", "conversation_history", "memory"]
MemoryType = Literal[
    "preference",
    "aspiration",
    "working_style",
    "learning_style",
    "challenge",
    "coaching_style",
    "routine",
]

CONSENT_VERSION = "2026-11-ai-1"

assert set(Category.__args__) == set(DATA_CATEGORIES)  # type: ignore[attr-defined]  # noqa: S101
assert set(MemoryType.__args__) == set(MEMORY_TYPES)  # type: ignore[attr-defined]  # noqa: S101


class _Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


# ---- action payloads (validated again at proposal time and at execution) ----------------


class CreateTask(_Strict):
    title: str = Field(max_length=120)
    scheduled_date: date
    start_minute: int = Field(ge=0, le=1439)
    end_minute: int | None = Field(default=None, ge=1, le=1439)
    priority: Literal["low", "medium", "high"] = "medium"
    category: Literal["work", "personal", "health", "learning", "home", "other"] = "personal"
    description: str | None = Field(default=None, max_length=1000)

    _t = field_validator("title")(clean_title)

    @model_validator(mode="after")
    def _times(self) -> CreateTask:
        if self.end_minute is not None and self.end_minute <= self.start_minute:
            raise ValueError("end_minute must be after start_minute")
        return self


class UpdateTask(_Strict):
    task_id: uuid.UUID
    title: str | None = Field(default=None, max_length=120)
    priority: Literal["low", "medium", "high"] | None = None
    description: str | None = Field(default=None, max_length=1000)


class UpdatePriority(_Strict):
    task_id: uuid.UUID
    priority: Literal["low", "medium", "high"]


class RescheduleTask(_Strict):
    task_id: uuid.UUID
    scheduled_date: date
    start_minute: int = Field(ge=0, le=1439)
    end_minute: int | None = Field(default=None, ge=1, le=1439)

    @model_validator(mode="after")
    def _times(self) -> RescheduleTask:
        if self.end_minute is not None and self.end_minute <= self.start_minute:
            raise ValueError("end_minute must be after start_minute")
        return self


class CreateGoal(_Strict):
    title: str = Field(max_length=120)
    category: Literal[
        "career", "education", "health", "finance", "relationships", "personal_growth", "other"
    ] = "personal_growth"
    target_date: date | None = None
    description: str | None = Field(default=None, max_length=1000)
    milestones: list[str] = Field(default_factory=list, max_length=10)

    _t = field_validator("title")(clean_title)

    @field_validator("milestones")
    @classmethod
    def _ms(cls, value: list[str]) -> list[str]:
        return [clean_title(m)[:120] for m in value]


class CreateMilestone(_Strict):
    goal_id: uuid.UUID
    title: str = Field(max_length=120)

    _t = field_validator("title")(clean_title)


class CreateHabit(_Strict):
    title: str = Field(max_length=80)
    schedule_mask: int = Field(default=127, ge=1, le=127)
    description: str | None = Field(default=None, max_length=500)

    _t = field_validator("title")(clean_title)


class CreateMemory(_Strict):
    memory_type: MemoryType
    content: str = Field(min_length=1, max_length=500)


ACTION_PAYLOADS: dict[str, type[_Strict]] = {
    "create_task": CreateTask,
    "update_task": UpdateTask,
    "reschedule_task": RescheduleTask,
    "update_priority": UpdatePriority,
    "create_goal": CreateGoal,
    "create_milestone": CreateMilestone,
    "create_habit": CreateHabit,
    "create_memory": CreateMemory,
}


# ---- structured model outputs -------------------------------------------------------------


class SuggestedAction(_Strict):
    action_type: str = Field(max_length=20)
    summary: str = Field(max_length=300)
    payload_json: str = Field(max_length=4000)
    # Why it is suggested, and which facts from the supplied data support it (shown to the
    # user as the model's reasoning, never treated as verified).
    explanation: str = Field(default="", max_length=500)
    evidence: list[str] = Field(default_factory=list, max_length=5)


class CoachOutput(_Strict):
    reply: str = Field(min_length=1, max_length=6000)
    suggested_actions: list[SuggestedAction] = Field(default_factory=list, max_length=5)


class ReviewOutput(_Strict):
    summary: str = Field(min_length=1, max_length=3000)
    completed: list[str] = Field(default_factory=list, max_length=20)
    remaining: list[str] = Field(default_factory=list, max_length=20)
    habits: list[str] = Field(default_factory=list, max_length=20)
    goals: list[str] = Field(default_factory=list, max_length=20)
    achievements: list[str] = Field(default_factory=list, max_length=10)
    improvements: list[str] = Field(default_factory=list, max_length=10)
    missing_information: list[str] = Field(default_factory=list, max_length=10)
    priorities: list[str] = Field(default_factory=list, max_length=5)
    reflection_questions: list[str] = Field(default_factory=list, max_length=3)
    evidence_references: list[str] = Field(default_factory=list, max_length=30)
    suggested_actions: list[SuggestedAction] = Field(default_factory=list, max_length=5)

    @field_validator(
        "completed",
        "remaining",
        "habits",
        "goals",
        "achievements",
        "improvements",
        "missing_information",
        "priorities",
        "reflection_questions",
        "evidence_references",
    )
    @classmethod
    def _cap_items(cls, value: list[str]) -> list[str]:
        return [v[:500] for v in value]


class PlanOutput(_Strict):
    summary: str = Field(min_length=1, max_length=2000)
    suggested_actions: list[SuggestedAction] = Field(default_factory=list, max_length=12)


class GoalOutput(_Strict):
    summary: str = Field(min_length=1, max_length=2000)
    milestones: list[str] = Field(min_length=1, max_length=8)
    weekly_routine: list[str] = Field(default_factory=list, max_length=7)
    tracking: list[str] = Field(default_factory=list, max_length=5)


def json_schema(model: type[BaseModel]) -> dict[str, Any]:
    """Strict JSON schema (all properties required, no extras) for provider structured output."""

    def strict(node: Any) -> Any:
        if isinstance(node, dict):
            node = {k: strict(v) for k, v in node.items() if k not in ("default", "title")}
            if node.get("type") == "object" and "properties" in node:
                node["required"] = list(node["properties"])
                node["additionalProperties"] = False
            return node
        if isinstance(node, list):
            return [strict(v) for v in node]
        return node

    schema = model.model_json_schema()
    defs = schema.pop("$defs", {})
    out = strict(schema)
    if defs:
        out["$defs"] = {k: strict(v) for k, v in defs.items()}
    return out


# ---- API envelopes --------------------------------------------------------------------------


class StatusResponse(BaseModel):
    configured: bool
    consent_version: str
    consent_given: bool
    ai_enabled: bool


class PreferencesResponse(BaseModel):
    ai_enabled: bool
    memory_enabled: bool
    permitted_categories: list[str]
    coaching_style: str
    preferred_language: str | None
    review_times: dict[str, str]
    consent_version: str | None
    consented_at: datetime | None
    current_consent_version: str = CONSENT_VERSION


class PreferencesUpdate(_Strict):
    ai_enabled: bool | None = None
    memory_enabled: bool | None = None
    permitted_categories: list[Category] | None = None
    coaching_style: Literal["gentle", "balanced", "direct"] | None = None
    preferred_language: Language | None = None
    review_times: dict[Literal["morning", "midday", "daily"], str] | None = None
    # Required (and must equal CONSENT_VERSION) when turning AI on.
    accept_consent_version: str | None = None

    @field_validator("review_times")
    @classmethod
    def _times(cls, value: dict[str, str] | None) -> dict[str, str] | None:
        if value is None:
            return None
        for v in value.values():
            hh, sep, mm = v.partition(":")
            if not (sep and hh.isdigit() and mm.isdigit() and int(hh) < 24 and int(mm) < 60):
                raise ValueError("times must be HH:MM")
        return value


class ChatRequest(_Strict):
    conversation_id: uuid.UUID | None = None
    message: str = Field(min_length=1, max_length=4000)
    language: Language = "en"
    timezone: str | None = Field(default=None, max_length=64)


class ProposalResponse(BaseModel):
    id: uuid.UUID
    action_type: str
    summary: str
    explanation: str | None = None
    evidence: list[str] = Field(default_factory=list)
    payload: dict[str, Any]
    original_payload: dict[str, Any] | None = None
    status: str
    revision: int
    validated_revision: int | None = None
    validation: dict[str, Any] | None = None
    edited: bool = False
    created_at: datetime
    expires_at: datetime
    executed_at: datetime | None = None
    undone_at: datetime | None = None
    can_undo: bool = False
    result: dict[str, Any] | None = None


class ProposalEdit(_Strict):
    """The user's edits; replaces the payload (schema-checked, then needs validation)."""

    payload: dict[str, Any]


class ConfirmRequest(_Strict):
    revision: int = Field(ge=1)
    idempotency_key: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")


class BatchItem(_Strict):
    id: uuid.UUID
    revision: int = Field(ge=1)


class BatchConfirmRequest(_Strict):
    items: list[BatchItem] = Field(min_length=1, max_length=20)
    idempotency_key: str = Field(min_length=8, max_length=48, pattern=r"^[A-Za-z0-9_-]+$")


class BatchResultItem(BaseModel):
    id: uuid.UUID
    ok: bool
    status: str | None = None
    error: str | None = None
    proposal: ProposalResponse | None = None


class BatchConfirmResponse(BaseModel):
    results: list[BatchResultItem]


class ActionTypeInfo(BaseModel):
    action_type: str
    available: bool


class OutcomesResponse(BaseModel):
    """Counts over the last 90 days (docs/AI_ACTION_PROTOCOL.md §8). Facts about what happened
    to suggestions, not a judgement of whether they helped."""

    proposed: int
    executed: int
    edited_before_execution: int
    rejected: int
    expired: int
    conflict_or_failed: int
    undone: int
    tasks_completed_after: int
    tasks_rescheduled_again: int


class MessageResponse(BaseModel):
    id: uuid.UUID
    role: str
    content: str
    status: str
    created_at: datetime


class ChatResponse(BaseModel):
    conversation_id: uuid.UUID
    message: MessageResponse
    proposals: list[ProposalResponse]
    context_freshness: dict[str, Any]


class ConversationSummary(BaseModel):
    id: uuid.UUID
    title: str
    created_at: datetime
    updated_at: datetime


class ConversationDetail(ConversationSummary):
    messages: list[MessageResponse]


class ConversationUpdate(_Strict):
    title: str = Field(min_length=1, max_length=120)


class ReviewRequest(_Strict):
    review_type: ReviewType
    date: DateType | None = None
    timezone: str | None = Field(default=None, max_length=64)
    language: Language = "en"
    force: bool = False


class ReviewResponse(BaseModel):
    id: uuid.UUID
    review_type: str
    period_start: date
    period_end: date
    language: str
    generation_status: str
    analytics_snapshot: dict[str, Any]
    content: dict[str, Any] | None
    prompt_version: str
    reflection: str | None
    created_at: datetime
    proposals: list[ProposalResponse] = Field(default_factory=list)


class ReflectionUpdate(_Strict):
    reflection: str | None = Field(default=None, max_length=2000)


class PlanRequest(_Strict):
    date: DateType
    available_from: int = Field(ge=0, le=1439)
    available_to: int = Field(ge=1, le=1440)
    focus: str | None = Field(default=None, max_length=500)
    language: Language = "en"
    timezone: str | None = Field(default=None, max_length=64)

    @model_validator(mode="after")
    def _window(self) -> PlanRequest:
        if self.available_to <= self.available_from:
            raise ValueError("available_to must be after available_from")
        return self


class PlanResponse(BaseModel):
    summary: str
    proposals: list[ProposalResponse]
    rejected: list[dict[str, str]]


class GoalDecomposeRequest(_Strict):
    title: str | None = Field(default=None, max_length=120)
    goal_id: uuid.UUID | None = None
    circumstances: str | None = Field(default=None, max_length=1000)
    language: Language = "en"

    @model_validator(mode="after")
    def _one(self) -> GoalDecomposeRequest:
        if (self.title is None) == (self.goal_id is None):
            raise ValueError("give either title or goal_id")
        return self


class GoalDecomposeResponse(BaseModel):
    summary: str
    milestones: list[str]
    weekly_routine: list[str]
    tracking: list[str]
    proposals: list[ProposalResponse]


class MemoryResponse(BaseModel):
    id: uuid.UUID
    memory_type: str
    content: str
    source: str
    confidence: str
    user_confirmed: bool
    created_at: datetime
    updated_at: datetime
    expires_at: datetime | None


class MemoryCreate(_Strict):
    memory_type: MemoryType
    content: str = Field(min_length=1, max_length=500)
    expires_at: datetime | None = None


class MemoryUpdate(_Strict):
    content: str | None = Field(default=None, min_length=1, max_length=500)
    memory_type: MemoryType | None = None
    expires_at: datetime | None = None


class UsageResponse(BaseModel):
    requests_today: int
    requests_this_month: int
    daily_limit: int
    monthly_limit: int
    input_tokens_this_month: int
    output_tokens_this_month: int
