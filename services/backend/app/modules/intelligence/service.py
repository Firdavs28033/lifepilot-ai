"""Intelligence orchestration: consent, context, provider calls, validation, persistence.

See docs/AI_ENGINE_ARCHITECTURE.md §3 for the request flow. Every method is scoped to one
authenticated user; nothing here accepts a user id from a client.
"""

from __future__ import annotations

import hashlib
import json
import time
import uuid
import zoneinfo
from datetime import date, datetime
from typing import Any, TypeVar

from pydantic import BaseModel, ValidationError
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.errors import AppError, NotFoundError
from app.infrastructure.database import utcnow
from app.modules.intelligence import analytics, safety
from app.modules.intelligence.actions import ActionService, Rejected
from app.modules.intelligence.context import PersonalContextBuilder
from app.modules.intelligence.gateway import AIMessage, AIProvider, AIRequest, ProviderError
from app.modules.intelligence.models import (
    AiActionProposal,
    AiConversation,
    AiMemory,
    AiMessage,
    AiPreferences,
    AiReview,
)
from app.modules.intelligence.planning import validate_day_plan
from app.modules.intelligence.prompts import TEMPLATES, Template
from app.modules.intelligence.schemas import (
    CONSENT_VERSION,
    ChatRequest,
    CoachOutput,
    GoalDecomposeRequest,
    GoalOutput,
    MemoryCreate,
    MemoryUpdate,
    PlanOutput,
    PlanRequest,
    PreferencesUpdate,
    ReviewOutput,
    ReviewRequest,
    SuggestedAction,
    json_schema,
)
from app.modules.intelligence.usage import UsageGuard
from app.modules.sync.service import SyncService

T = TypeVar("T", bound=BaseModel)

HISTORY_MESSAGES = 12
REVIEW_TEMPLATES = {
    "morning": "morning_briefing",
    "midday": "midday_review",
    "daily": "daily_review",
    "weekly": "weekly_review",
    "monthly": "monthly_review",
}


class AiConsentRequiredError(AppError):
    status_code = 403
    code = "ai_consent_required"
    message = "Turn on AI features and accept the AI privacy notice first."


class AiCategoryRequiredError(AppError):
    status_code = 403
    code = "ai_category_required"
    message = "This feature needs access to data you have not shared with the AI."


class AiUnavailableError(AppError):
    status_code = 503
    code = "ai_unavailable"
    message = "The AI service is not available right now."


class AiProviderFailedError(AppError):
    status_code = 502
    code = "ai_provider_error"
    message = "The AI service could not answer. Please try again."

    def __init__(self, kind: str) -> None:
        super().__init__(code=f"ai_{kind}" if kind in ("timeout", "refused") else None)


def resolve_today(timezone: str | None) -> tuple[date, str]:
    try:
        tz = zoneinfo.ZoneInfo(timezone) if timezone else zoneinfo.ZoneInfo("UTC")
    except (zoneinfo.ZoneInfoNotFoundError, ValueError):
        tz = zoneinfo.ZoneInfo("UTC")
    return datetime.now(tz).date(), str(tz)


class IntelligenceService:
    def __init__(
        self,
        db: AsyncSession,
        settings: Settings,
        user_id: uuid.UUID,
        provider: AIProvider | None,
        inflight: set[uuid.UUID],
    ) -> None:
        self._db = db
        self._settings = settings
        self._user_id = user_id
        self._provider = provider
        self._inflight = inflight
        self._usage = UsageGuard(db, settings, inflight)

    # ---- preferences and consent ----------------------------------------------------------

    async def preferences(self) -> AiPreferences:
        prefs = await self._db.get(AiPreferences, self._user_id)
        if prefs is None:
            prefs = AiPreferences(
                user_id=self._user_id,
                ai_enabled=False,
                memory_enabled=False,
                permitted_categories=[],
                coaching_style="balanced",
                review_times={},
            )
        return prefs

    def consent_valid(self, prefs: AiPreferences) -> bool:
        return bool(prefs.ai_enabled) and prefs.consent_version == CONSENT_VERSION

    async def update_preferences(self, update: PreferencesUpdate) -> AiPreferences:
        prefs = await self.preferences()
        if prefs not in self._db:
            self._db.add(prefs)
        changes = update.model_dump(exclude_unset=True)
        accepted = changes.pop("accept_consent_version", None)
        if changes.get("ai_enabled") is True and prefs.consent_version != CONSENT_VERSION:
            if accepted != CONSENT_VERSION:
                raise AiConsentRequiredError
        if accepted == CONSENT_VERSION:
            prefs.consent_version = CONSENT_VERSION
            prefs.consented_at = utcnow()
        for key, value in changes.items():
            setattr(prefs, key, value)
        prefs.updated_at = utcnow()
        await self._db.commit()
        return prefs

    async def _require_ai(self) -> AiPreferences:
        prefs = await self.preferences()
        if not self.consent_valid(prefs):
            raise AiConsentRequiredError
        if not self._settings.ai_configured or self._provider is None:
            raise AiUnavailableError
        return prefs

    # ---- provider call ----------------------------------------------------------------------

    async def _call(
        self,
        feature: str,
        template: Template,
        language: str,
        messages: list[AIMessage],
        schema: type[T],
        *,
        tier: str = "standard",
    ) -> T:
        assert self._provider is not None  # noqa: S101 - checked by _require_ai
        await self._usage.check(self._user_id)
        self._inflight.add(self._user_id)
        try:
            request = AIRequest(
                system=template.system(language),
                messages=messages,
                max_output_tokens=self._settings.ai_max_output_tokens,
                json_schema=json_schema(schema),
                tier=tier,  # type: ignore[arg-type]
            )
            for attempt in range(2):  # one repair attempt for malformed output
                started = time.monotonic()
                try:
                    result = await self._provider.generate(request)
                except ProviderError as exc:
                    await self._usage.record(
                        self._user_id,
                        feature=feature,
                        model="unknown",
                        status=exc.kind
                        if exc.kind in ("timeout", "refused")
                        else ("invalid_output" if exc.kind == "invalid_output" else "error"),
                        latency_ms=int((time.monotonic() - started) * 1000),
                    )
                    if exc.kind == "invalid_output" and attempt == 0:
                        continue
                    raise AiProviderFailedError(exc.kind) from exc
                latency = int((time.monotonic() - started) * 1000)
                try:
                    parsed = schema.model_validate(result.parsed or {})
                except ValidationError:
                    await self._usage.record(
                        self._user_id,
                        feature=feature,
                        model=result.model,
                        status="invalid_output",
                        input_tokens=result.input_tokens,
                        output_tokens=result.output_tokens,
                        latency_ms=latency,
                    )
                    if attempt == 0:
                        request = AIRequest(
                            system=request.system,
                            messages=[
                                *messages,
                                AIMessage("assistant", result.text[:2000] or "{}"),
                                AIMessage(
                                    "user",
                                    "That reply did not match the required JSON schema. "
                                    "Reply again with only valid JSON in that schema.",
                                ),
                            ],
                            max_output_tokens=request.max_output_tokens,
                            json_schema=request.json_schema,
                            tier=request.tier,
                        )
                        continue
                    raise AiProviderFailedError("invalid_output") from None
                await self._usage.record(
                    self._user_id,
                    feature=feature,
                    model=result.model,
                    status="ok",
                    input_tokens=result.input_tokens,
                    output_tokens=result.output_tokens,
                    latency_ms=latency,
                )
                return parsed
            raise AiProviderFailedError("invalid_output")
        finally:
            self._inflight.discard(self._user_id)

    def _budget_chars(self) -> int:
        # ~3 characters per token, leaving half the input budget for instructions and history.
        return self._settings.ai_max_input_tokens * 3 // 2

    async def _proposals(
        self,
        today: date,
        actions: list[SuggestedAction],
        *,
        conversation_id: uuid.UUID | None = None,
        review_id: uuid.UUID | None = None,
    ) -> list[AiActionProposal]:
        service = ActionService(self._db, self._user_id, today)
        created = []
        for action in actions:
            try:
                raw = json.loads(action.payload_json)
                if not isinstance(raw, dict):
                    continue
                created.append(
                    await service.propose(
                        action.action_type,
                        action.summary,
                        raw,
                        explanation=action.explanation,
                        evidence=action.evidence,
                        conversation_id=conversation_id,
                        review_id=review_id,
                    )
                )
            except (json.JSONDecodeError, Rejected):
                continue  # invalid or unauthorized suggestions are dropped, never executed
        return created

    # ---- coach chat -------------------------------------------------------------------------

    async def _conversation(self, conversation_id: uuid.UUID | None, first: str) -> AiConversation:
        if conversation_id is not None:
            conv = (
                await self._db.execute(
                    select(AiConversation).where(
                        AiConversation.id == conversation_id,
                        AiConversation.user_id == self._user_id,
                    )
                )
            ).scalar_one_or_none()
            if conv is None:
                raise NotFoundError
            return conv
        title = " ".join(first.split())[:60] or "Conversation"
        conv = AiConversation(user_id=self._user_id, title=title)
        self._db.add(conv)
        await self._db.flush()
        return conv

    async def _history(self, conversation_id: uuid.UUID) -> list[AIMessage]:
        rows = list(
            (
                await self._db.execute(
                    select(AiMessage)
                    .where(
                        AiMessage.conversation_id == conversation_id,
                        AiMessage.user_id == self._user_id,
                        AiMessage.status == "complete",
                    )
                    .order_by(AiMessage.created_at.desc())
                    .limit(HISTORY_MESSAGES)
                )
            ).scalars()
        )
        history = [AIMessage(m.role, m.content) for m in reversed(rows)]  # type: ignore[arg-type]
        while history and history[0].role != "user":
            history.pop(0)
        return history

    async def chat(self, req: ChatRequest) -> dict[str, Any]:
        today, _ = resolve_today(req.timezone)
        if safety.is_crisis(req.message):
            # Answered by fixed, supportive text; never sent to the provider.
            conv = await self._conversation(req.conversation_id, req.message)
            self._db.add(
                AiMessage(
                    conversation_id=conv.id,
                    user_id=self._user_id,
                    role="user",
                    content=req.message,
                    status="safety",
                )
            )
            reply = AiMessage(
                conversation_id=conv.id,
                user_id=self._user_id,
                role="assistant",
                content=safety.crisis_response(req.language),
                status="safety",
            )
            self._db.add(reply)
            conv.updated_at = utcnow()
            await self._db.commit()
            return {"conversation": conv, "message": reply, "proposals": [], "freshness": {}}

        prefs = await self._require_ai()
        conv = await self._conversation(req.conversation_id, req.message)
        builder = PersonalContextBuilder(self._db, self._user_id, prefs)
        bundle = await builder.build("chat", as_of=today, budget_chars=self._budget_chars())
        history = await self._history(conv.id) if builder.allows("conversation_history") else []
        turn = (
            f"{safety.user_data(bundle.data)}\n\nThe user's message:\n"
            f"{safety.user_data({'message': req.message})}"
        )
        out = await self._call(
            "chat",
            TEMPLATES["coach_system"],
            req.language,
            [*history, AIMessage("user", turn)],
            CoachOutput,
            tier="light",
        )
        self._db.add(
            AiMessage(
                conversation_id=conv.id, user_id=self._user_id, role="user", content=req.message
            )
        )
        reply = AiMessage(
            conversation_id=conv.id, user_id=self._user_id, role="assistant", content=out.reply
        )
        self._db.add(reply)
        await self._db.flush()
        proposals = await self._proposals(today, out.suggested_actions, conversation_id=conv.id)
        conv.updated_at = utcnow()
        await self._db.commit()
        return {
            "conversation": conv,
            "message": reply,
            "proposals": proposals,
            "freshness": bundle.freshness,
        }

    async def conversations(self) -> list[AiConversation]:
        return list(
            (
                await self._db.execute(
                    select(AiConversation)
                    .where(AiConversation.user_id == self._user_id)
                    .order_by(AiConversation.updated_at.desc())
                    .limit(100)
                )
            ).scalars()
        )

    async def conversation(
        self, conversation_id: uuid.UUID
    ) -> tuple[AiConversation, list[AiMessage]]:
        conv = await self._conversation(conversation_id, "")
        messages = list(
            (
                await self._db.execute(
                    select(AiMessage)
                    .where(AiMessage.conversation_id == conv.id, AiMessage.user_id == self._user_id)
                    .order_by(AiMessage.created_at)
                )
            ).scalars()
        )
        return conv, messages

    async def rename_conversation(self, conversation_id: uuid.UUID, title: str) -> AiConversation:
        conv = await self._conversation(conversation_id, "")
        conv.title = title.strip()[:120] or conv.title
        conv.updated_at = utcnow()
        await self._db.commit()
        return conv

    async def delete_conversation(self, conversation_id: uuid.UUID) -> None:
        conv = await self._conversation(conversation_id, "")
        await self._db.delete(conv)  # messages cascade; excluded from all later retrieval
        await self._db.commit()

    # ---- reviews ----------------------------------------------------------------------------

    async def generate_review(self, req: ReviewRequest) -> tuple[AiReview, list[AiActionProposal]]:
        today, tz = resolve_today(req.timezone)
        prefs = await self.preferences()
        day = req.date or today
        if req.review_type in ("morning", "midday"):
            day = today
        kind = {"morning": "daily", "midday": "daily"}.get(req.review_type, req.review_type)
        period = analytics.period_for(kind, day)  # type: ignore[arg-type]
        # Facts come from synced data the user has permitted (all of it when AI is off:
        # deterministic analytics never leave the server).
        if self.consent_valid(prefs):
            life = await PersonalContextBuilder(self._db, self._user_id, prefs).life_data()
        else:
            life = analytics.LifeData.from_export(
                await SyncService(self._db, self._user_id).export()
            )
        snap = analytics.snapshot(life, period, min(today, period.end))
        snap_hash = hashlib.sha256(
            json.dumps(snap, sort_keys=True, default=str).encode()
        ).hexdigest()
        template = TEMPLATES[REVIEW_TEMPLATES[req.review_type]]
        if not req.force:
            existing = (
                (
                    await self._db.execute(
                        select(AiReview).where(
                            AiReview.user_id == self._user_id,
                            AiReview.review_type == req.review_type,
                            AiReview.period_start == period.start,
                            AiReview.language == req.language,
                            AiReview.snapshot_hash == snap_hash,
                            AiReview.generation_status != "failed",
                        )
                    )
                )
                .scalars()
                .first()
            )
            if existing is not None:
                return existing, []  # unchanged data: no duplicate AI request
        review = AiReview(
            user_id=self._user_id,
            review_type=req.review_type,
            period_start=period.start,
            period_end=period.end,
            timezone=tz,
            language=req.language,
            analytics_snapshot=snap,
            snapshot_hash=snap_hash,
            prompt_version=template.version,
            generation_status="deterministic_only",
            content=None,
        )
        proposals: list[AiActionProposal] = []
        ai_ready = self.consent_valid(prefs) and self._settings.ai_configured and self._provider
        if ai_ready:
            try:
                out = await self._call(
                    f"review_{req.review_type}",
                    template,
                    req.language,
                    [AIMessage("user", safety.user_data({"analytics": snap}))],
                    ReviewOutput,
                    tier="light" if req.review_type in ("morning", "midday") else "standard",
                )
            except AiProviderFailedError:
                review.content = {"fallback_reason": "provider_error"}
            else:
                known = _snapshot_ids(snap)
                content = out.model_dump(exclude={"suggested_actions"})
                content["evidence_references"] = [
                    r for r in out.evidence_references if r in known or r.split(".")[0] in snap
                ]
                review.content = content
                review.generation_status = "generated"
                review.model = None
                self._db.add(review)
                await self._db.flush()
                proposals = await self._proposals(today, out.suggested_actions, review_id=review.id)
        self._db.add(review)
        await self._db.commit()
        return review, proposals

    async def reviews(self, review_type: str | None, limit: int = 30) -> list[AiReview]:
        stmt = select(AiReview).where(AiReview.user_id == self._user_id)
        if review_type:
            stmt = stmt.where(AiReview.review_type == review_type)
        stmt = stmt.order_by(AiReview.created_at.desc()).limit(limit)
        return list((await self._db.execute(stmt)).scalars())

    async def review(self, review_id: uuid.UUID) -> AiReview:
        review = (
            await self._db.execute(
                select(AiReview).where(AiReview.id == review_id, AiReview.user_id == self._user_id)
            )
        ).scalar_one_or_none()
        if review is None:
            raise NotFoundError
        return review

    async def set_reflection(self, review_id: uuid.UUID, text: str | None) -> AiReview:
        review = await self.review(review_id)
        review.reflection = text
        await self._db.commit()
        return review

    # ---- planning and goals -------------------------------------------------------------------

    async def plan(self, req: PlanRequest) -> dict[str, Any]:
        prefs = await self._require_ai()
        builder = PersonalContextBuilder(self._db, self._user_id, prefs)
        if not builder.allows("tasks"):
            raise AiCategoryRequiredError
        today, _ = resolve_today(req.timezone)
        bundle = await builder.build("planning", as_of=req.date, budget_chars=self._budget_chars())
        outcomes = await ActionService(self._db, self._user_id, today).outcomes()
        if outcomes["proposed"]:
            # Counts only, labelled inferred: acceptance is not evidence that a plan helped.
            bundle.data["earlier_suggestions"] = {**outcomes, "provenance": "inferred"}
        request = {
            "plan_for": req.date.isoformat(),
            "available_from_minute": req.available_from,
            "available_to_minute": req.available_to,
            "focus": req.focus,
            "context": bundle.data,
        }
        out = await self._call(
            "plan",
            TEMPLATES["smart_planner"],
            req.language,
            [AIMessage("user", safety.user_data(request))],
            PlanOutput,
        )
        assert bundle.life is not None  # noqa: S101
        parsed: list[tuple[str, dict[str, Any]]] = []
        for s in out.suggested_actions:
            try:
                raw = json.loads(s.payload_json)
            except json.JSONDecodeError:
                raw = {}
            parsed.append((s.action_type, raw if isinstance(raw, dict) else {}))
        accepted, rejected = validate_day_plan(
            req.date, (req.available_from, req.available_to), bundle.life.tasks, parsed
        )
        service = self.actions(req.timezone)
        proposals: list[AiActionProposal] = []
        rejected_out = [
            {"summary": out.suggested_actions[i].summary, "reason": reason}
            for i, reason in rejected
        ]
        for i in accepted:
            try:
                proposals.append(
                    await service.propose(
                        parsed[i][0],
                        out.suggested_actions[i].summary,
                        parsed[i][1],
                        explanation=out.suggested_actions[i].explanation,
                        evidence=out.suggested_actions[i].evidence,
                        window=[req.available_from, req.available_to],
                    )
                )
            except Rejected as exc:
                rejected_out.append(
                    {"summary": out.suggested_actions[i].summary, "reason": exc.reason}
                )
        await self._db.commit()
        return {"summary": out.summary, "proposals": proposals, "rejected": rejected_out}

    async def decompose_goal(self, req: GoalDecomposeRequest) -> dict[str, Any]:
        prefs = await self._require_ai()
        today, _ = resolve_today(None)
        goal_title = req.title
        if req.goal_id is not None:
            current = await SyncService(self._db, self._user_id).current("goal", req.goal_id)
            if current is None or current.deleted or current.data is None:
                raise NotFoundError
            goal_title = current.data["title"]
        payload = {"goal": goal_title, "circumstances": req.circumstances}
        if PersonalContextBuilder(self._db, self._user_id, prefs).allows("goals") and req.goal_id:
            payload["existing_goal_id"] = str(req.goal_id)
        out = await self._call(
            "goal",
            TEMPLATES["goal_breakdown"],
            req.language,
            [AIMessage("user", safety.user_data(payload))],
            GoalOutput,
        )
        service = ActionService(self._db, self._user_id, today)
        proposals = []
        try:
            if req.goal_id is None:
                proposals.append(
                    await service.propose(
                        "create_goal",
                        f"Create goal: {goal_title}"[:300],
                        {"title": goal_title, "milestones": out.milestones},
                    )
                )
            else:
                for title in out.milestones:
                    proposals.append(
                        await service.propose(
                            "create_milestone",
                            f"Add milestone: {title}"[:300],
                            {"goal_id": str(req.goal_id), "title": title},
                        )
                    )
        except Rejected:
            pass
        await self._db.commit()
        return {**out.model_dump(), "proposals": proposals}

    # ---- actions ----------------------------------------------------------------------------

    def actions(self, timezone: str | None = None) -> ActionService:
        """Action service in the user's time zone. Without one, dates are checked in UTC and
        times of day are not (the app always sends its zone)."""
        today, zone = resolve_today(timezone)
        now_minute = None
        if timezone:
            now = datetime.now(zoneinfo.ZoneInfo(zone))
            now_minute = now.hour * 60 + now.minute
        return ActionService(self._db, self._user_id, today, now_minute=now_minute)

    async def require_consent(self) -> None:
        """Validating or executing AI suggestions needs current consent (not a provider)."""
        if not self.consent_valid(await self.preferences()):
            raise AiConsentRequiredError

    # ---- memories ---------------------------------------------------------------------------

    async def memories(self) -> list[AiMemory]:
        return list(
            (
                await self._db.execute(
                    select(AiMemory)
                    .where(AiMemory.user_id == self._user_id)
                    .order_by(AiMemory.updated_at.desc())
                )
            ).scalars()
        )

    async def _memory(self, memory_id: uuid.UUID) -> AiMemory:
        memory = (
            await self._db.execute(
                select(AiMemory).where(AiMemory.id == memory_id, AiMemory.user_id == self._user_id)
            )
        ).scalar_one_or_none()
        if memory is None:
            raise NotFoundError
        return memory

    async def create_memory(self, body: MemoryCreate) -> AiMemory:
        memory = AiMemory(
            user_id=self._user_id,
            memory_type=body.memory_type,
            content=body.content.strip(),
            source="user",
            confidence="stated",
            user_confirmed=True,
            expires_at=body.expires_at,
        )
        self._db.add(memory)
        await self._db.commit()
        return memory

    async def update_memory(self, memory_id: uuid.UUID, body: MemoryUpdate) -> AiMemory:
        memory = await self._memory(memory_id)
        for key, value in body.model_dump(exclude_unset=True).items():
            setattr(memory, key, value)
        memory.user_confirmed = True  # an edit by the user is a confirmation
        memory.updated_at = utcnow()
        await self._db.commit()
        return memory

    async def delete_memory(self, memory_id: uuid.UUID) -> None:
        memory = await self._memory(memory_id)
        await self._db.delete(memory)  # hard delete: never used again
        await self._db.commit()

    async def clear_memories(self) -> None:
        await self._db.execute(delete(AiMemory).where(AiMemory.user_id == self._user_id))
        await self._db.commit()

    # ---- usage and export -------------------------------------------------------------------

    async def usage(self) -> dict[str, int]:
        return await self._usage.summary(self._user_id)

    async def export(self) -> dict[str, Any]:
        """All AI data of this user for the account export (no secrets, no provider payloads)."""
        prefs = await self._db.get(AiPreferences, self._user_id)
        convs = await self.conversations()
        out: dict[str, Any] = {
            "preferences": None
            if prefs is None
            else {
                "ai_enabled": prefs.ai_enabled,
                "memory_enabled": prefs.memory_enabled,
                "permitted_categories": prefs.permitted_categories,
                "coaching_style": prefs.coaching_style,
                "consent_version": prefs.consent_version,
                "consented_at": prefs.consented_at.isoformat() if prefs.consented_at else None,
            },
            "conversations": [],
            "memories": [
                {
                    "type": m.memory_type,
                    "content": m.content,
                    "source": m.source,
                    "confirmed": m.user_confirmed,
                    "created_at": m.created_at.isoformat(),
                }
                for m in await self.memories()
            ],
            "reviews": [
                {
                    "type": r.review_type,
                    "period_start": r.period_start.isoformat(),
                    "period_end": r.period_end.isoformat(),
                    "status": r.generation_status,
                    "content": r.content,
                    "reflection": r.reflection,
                    "created_at": r.created_at.isoformat(),
                }
                for r in await self.reviews(None, limit=1000)
            ],
            "action_proposals": [
                {
                    "type": p.action_type,
                    "summary": p.summary,
                    "status": p.status,
                    "created_at": p.created_at.isoformat(),
                }
                for p in (
                    await self._db.execute(
                        select(AiActionProposal).where(AiActionProposal.user_id == self._user_id)
                    )
                ).scalars()
            ],
            "usage_last_30_days": await self.usage(),
        }
        for conv in convs:
            _, messages = await self.conversation(conv.id)
            out["conversations"].append(
                {
                    "title": conv.title,
                    "created_at": conv.created_at.isoformat(),
                    "messages": [
                        {
                            "role": m.role,
                            "content": m.content,
                            "created_at": m.created_at.isoformat(),
                        }
                        for m in messages
                    ],
                }
            )
        return out


def _snapshot_ids(snap: dict[str, Any]) -> set[str]:
    ids: set[str] = set()

    def walk(node: Any) -> None:
        if isinstance(node, dict):
            for k, v in node.items():
                if k in ("id", "habit_id", "goal_id") and isinstance(v, str):
                    ids.add(v)
                walk(v)
        elif isinstance(node, list):
            for v in node:
                walk(v)

    walk(snap)
    return ids
