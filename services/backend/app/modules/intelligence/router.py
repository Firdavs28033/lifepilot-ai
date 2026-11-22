"""`/api/v1/ai/*` endpoints. Authentication, ownership and consent are enforced for every
route; user ids come only from the access token."""

from __future__ import annotations

import uuid
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Query, Request, Response, status

from app.api.deps import AppSettings, CurrentPrincipal, DbSession, Limits, no_store
from app.core.errors import ErrorResponse
from app.modules.intelligence.actions import action_registry
from app.modules.intelligence.models import AiActionProposal, AiMemory, AiMessage, AiReview
from app.modules.intelligence.schemas import (
    CONSENT_VERSION,
    ActionTypeInfo,
    BatchConfirmRequest,
    BatchConfirmResponse,
    BatchResultItem,
    ChatRequest,
    ChatResponse,
    ConfirmRequest,
    ConversationDetail,
    ConversationSummary,
    ConversationUpdate,
    GoalDecomposeRequest,
    GoalDecomposeResponse,
    MemoryCreate,
    MemoryResponse,
    MemoryUpdate,
    MessageResponse,
    OutcomesResponse,
    PlanRequest,
    PlanResponse,
    PreferencesResponse,
    PreferencesUpdate,
    ProposalEdit,
    ProposalResponse,
    ReflectionUpdate,
    ReviewRequest,
    ReviewResponse,
    StatusResponse,
    UsageResponse,
)
from app.modules.intelligence.service import IntelligenceService

_errors: dict[int | str, dict[str, Any]] = {
    code: {"model": ErrorResponse} for code in (401, 403, 404, 409, 422, 429, 502, 503)
}
router = APIRouter(prefix="/ai", tags=["ai"], dependencies=[Depends(no_store)], responses=_errors)


def get_service(
    request: Request, principal: CurrentPrincipal, db: DbSession, settings: AppSettings
) -> IntelligenceService:
    state = request.app.state
    return IntelligenceService(
        db, settings, principal.user.id, getattr(state, "ai_provider", None), state.ai_inflight
    )


Service = Annotated[IntelligenceService, Depends(get_service)]


async def _ai_rate(principal: CurrentPrincipal, limit: Limits) -> None:
    await limit("ai_user", str(principal.user.id))


AiRate = Depends(_ai_rate)


def _proposal(p: AiActionProposal) -> ProposalResponse:
    return ProposalResponse(
        id=p.id,
        action_type=p.action_type,
        summary=p.summary,
        explanation=p.explanation,
        evidence=p.evidence or [],
        payload=p.payload,
        original_payload=p.original_payload,
        status=p.status,
        revision=p.revision,
        validated_revision=p.validated_revision,
        validation=p.validation,
        edited=p.edited,
        created_at=p.created_at,
        expires_at=p.expires_at,
        executed_at=p.executed_at,
        undone_at=p.undone_at,
        can_undo=p.status == "executed" and p.undone_at is None and bool(p.undo),
        result=p.result,
    )


def _message(m: AiMessage) -> MessageResponse:
    return MessageResponse(
        id=m.id, role=m.role, content=m.content, status=m.status, created_at=m.created_at
    )


def _review(r: AiReview, proposals: list[AiActionProposal] | None = None) -> ReviewResponse:
    return ReviewResponse(
        id=r.id,
        review_type=r.review_type,
        period_start=r.period_start,
        period_end=r.period_end,
        language=r.language,
        generation_status=r.generation_status,
        analytics_snapshot=r.analytics_snapshot,
        content=r.content,
        prompt_version=r.prompt_version,
        reflection=r.reflection,
        created_at=r.created_at,
        proposals=[_proposal(p) for p in proposals or []],
    )


def _memory(m: AiMemory) -> MemoryResponse:
    return MemoryResponse(
        id=m.id,
        memory_type=m.memory_type,
        content=m.content,
        source=m.source,
        confidence=m.confidence,
        user_confirmed=m.user_confirmed,
        created_at=m.created_at,
        updated_at=m.updated_at,
        expires_at=m.expires_at,
    )


# ---- status, preferences, usage ----------------------------------------------


@router.get("/status")
async def ai_status(service: Service, settings: AppSettings) -> StatusResponse:
    prefs = await service.preferences()
    return StatusResponse(
        configured=settings.ai_configured,
        consent_version=CONSENT_VERSION,
        consent_given=prefs.consent_version == CONSENT_VERSION,
        ai_enabled=bool(prefs.ai_enabled),
    )


def _prefs(p: Any) -> PreferencesResponse:
    return PreferencesResponse(
        ai_enabled=bool(p.ai_enabled),
        memory_enabled=bool(p.memory_enabled),
        permitted_categories=list(p.permitted_categories or []),
        coaching_style=p.coaching_style,
        preferred_language=p.preferred_language,
        review_times=dict(p.review_times or {}),
        consent_version=p.consent_version,
        consented_at=p.consented_at,
    )


@router.get("/preferences")
async def get_preferences(service: Service) -> PreferencesResponse:
    return _prefs(await service.preferences())


@router.patch("/preferences")
async def update_preferences(body: PreferencesUpdate, service: Service) -> PreferencesResponse:
    return _prefs(await service.update_preferences(body))


@router.get("/usage")
async def usage(service: Service) -> UsageResponse:
    return UsageResponse(**await service.usage())


# ---- chat and conversations ----------------------------------------------


@router.post("/chat", dependencies=[AiRate])
async def chat(body: ChatRequest, service: Service) -> ChatResponse:
    out = await service.chat(body)
    return ChatResponse(
        conversation_id=out["conversation"].id,
        message=_message(out["message"]),
        proposals=[_proposal(p) for p in out["proposals"]],
        context_freshness=out["freshness"],
    )


@router.get("/conversations")
async def conversations(service: Service) -> list[ConversationSummary]:
    return [
        ConversationSummary(
            id=c.id, title=c.title, created_at=c.created_at, updated_at=c.updated_at
        )
        for c in await service.conversations()
    ]


@router.get("/conversations/{conversation_id}")
async def conversation(conversation_id: uuid.UUID, service: Service) -> ConversationDetail:
    conv, messages = await service.conversation(conversation_id)
    return ConversationDetail(
        id=conv.id,
        title=conv.title,
        created_at=conv.created_at,
        updated_at=conv.updated_at,
        messages=[_message(m) for m in messages],
    )


@router.patch("/conversations/{conversation_id}")
async def rename_conversation(
    conversation_id: uuid.UUID, body: ConversationUpdate, service: Service
) -> ConversationSummary:
    c = await service.rename_conversation(conversation_id, body.title)
    return ConversationSummary(
        id=c.id, title=c.title, created_at=c.created_at, updated_at=c.updated_at
    )


@router.delete("/conversations/{conversation_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_conversation(conversation_id: uuid.UUID, service: Service) -> Response:
    await service.delete_conversation(conversation_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


# ---- reviews ----------------------------------------------


@router.post("/reviews/generate", dependencies=[AiRate])
async def generate_review(body: ReviewRequest, service: Service) -> ReviewResponse:
    review, proposals = await service.generate_review(body)
    return _review(review, proposals)


@router.get("/reviews")
async def list_reviews(
    service: Service,
    review_type: Annotated[str | None, Query(max_length=10)] = None,
) -> list[ReviewResponse]:
    return [_review(r) for r in await service.reviews(review_type)]


@router.get("/reviews/{review_id}")
async def get_review(review_id: uuid.UUID, service: Service) -> ReviewResponse:
    return _review(await service.review(review_id))


@router.patch("/reviews/{review_id}")
async def set_reflection(
    review_id: uuid.UUID, body: ReflectionUpdate, service: Service
) -> ReviewResponse:
    return _review(await service.set_reflection(review_id, body.reflection))


# ---- planning and goals ----------------------------------------------


@router.post("/plans/propose", dependencies=[AiRate])
async def propose_plan(body: PlanRequest, service: Service) -> PlanResponse:
    out = await service.plan(body)
    return PlanResponse(
        summary=out["summary"],
        proposals=[_proposal(p) for p in out["proposals"]],
        rejected=out["rejected"],
    )


@router.post("/goals/decompose", dependencies=[AiRate])
async def decompose_goal(body: GoalDecomposeRequest, service: Service) -> GoalDecomposeResponse:
    out = await service.decompose_goal(body)
    return GoalDecomposeResponse(
        summary=out["summary"],
        milestones=out["milestones"],
        weekly_routine=out["weekly_routine"],
        tracking=out["tracking"],
        proposals=[_proposal(p) for p in out["proposals"]],
    )


# ---- action proposals ----------------------------------------------


Zone = Annotated[str | None, Query(max_length=64)]


@router.get("/actions")
async def pending_actions(service: Service) -> list[ProposalResponse]:
    return [_proposal(p) for p in await service.actions().pending()]


@router.get("/actions/types")
async def action_types() -> list[ActionTypeInfo]:
    return [ActionTypeInfo(**t) for t in action_registry()]


@router.get("/actions/outcomes")
async def action_outcomes(service: Service) -> OutcomesResponse:
    return OutcomesResponse(**await service.actions().outcomes())


@router.post("/actions/batch/confirm")
async def confirm_actions(
    body: BatchConfirmRequest, service: Service, timezone: Zone = None
) -> BatchConfirmResponse:
    await service.require_consent()
    results = await service.actions(timezone).confirm_batch(
        [(i.id, i.revision) for i in body.items], body.idempotency_key
    )
    return BatchConfirmResponse(
        results=[
            BatchResultItem(
                id=r["id"],
                ok=r["ok"],
                status=r.get("status"),
                error=r.get("error"),
                proposal=_proposal(r["proposal"]) if r.get("proposal") else None,
            )
            for r in results
        ]
    )


@router.get("/actions/{proposal_id}")
async def get_action(proposal_id: uuid.UUID, service: Service) -> ProposalResponse:
    return _proposal(await service.actions().get(proposal_id))


@router.patch("/actions/{proposal_id}")
async def edit_action(
    proposal_id: uuid.UUID, body: ProposalEdit, service: Service, timezone: Zone = None
) -> ProposalResponse:
    await service.require_consent()
    return _proposal(await service.actions(timezone).edit(proposal_id, body.payload))


@router.post("/actions/{proposal_id}/validate")
async def validate_action(
    proposal_id: uuid.UUID, service: Service, timezone: Zone = None
) -> ProposalResponse:
    await service.require_consent()
    return _proposal(await service.actions(timezone).validate(proposal_id))


@router.post("/actions/{proposal_id}/confirm")
async def confirm_action(
    proposal_id: uuid.UUID, body: ConfirmRequest, service: Service, timezone: Zone = None
) -> ProposalResponse:
    await service.require_consent()
    return _proposal(
        await service.actions(timezone).confirm(proposal_id, body.revision, body.idempotency_key)
    )


@router.post("/actions/{proposal_id}/reject")
async def reject_action(proposal_id: uuid.UUID, service: Service) -> ProposalResponse:
    return _proposal(await service.actions().reject(proposal_id))


@router.post("/actions/{proposal_id}/undo")
async def undo_action(proposal_id: uuid.UUID, service: Service) -> ProposalResponse:
    return _proposal(await service.actions().undo(proposal_id))


# ---- memories ----------------------------------------------


@router.get("/memories")
async def list_memories(service: Service) -> list[MemoryResponse]:
    return [_memory(m) for m in await service.memories()]


@router.post("/memories", status_code=status.HTTP_201_CREATED)
async def create_memory(body: MemoryCreate, service: Service) -> MemoryResponse:
    return _memory(await service.create_memory(body))


@router.patch("/memories/{memory_id}")
async def update_memory(
    memory_id: uuid.UUID, body: MemoryUpdate, service: Service
) -> MemoryResponse:
    return _memory(await service.update_memory(memory_id, body))


@router.delete("/memories/{memory_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_memory(memory_id: uuid.UUID, service: Service) -> Response:
    await service.delete_memory(memory_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.delete("/memories", status_code=status.HTTP_204_NO_CONTENT)
async def clear_memories(service: Service) -> Response:
    await service.clear_memories()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
