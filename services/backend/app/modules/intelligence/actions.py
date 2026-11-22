"""AI action proposals (docs/AI_ACTION_PROTOCOL.md).

USER REQUEST → AI PROPOSAL → schema validation → authorization → business rules → preview →
explicit confirmation → transactional execution **through SyncService** → sync → result.

* Only the allow-listed action types exist (no deletion, no account or security changes).
* Proposals are scoped to the user, expire after 24 h and execute at most once.
* Edits carry the entity's server version from proposal time; if the entity changed since,
  the sync conflict rules reject the write and the proposal fails as ``stale``.
* Executed changes get deterministic sync operation ids, so a repeated confirmation is a
  no-op (``already_applied``) and every device receives the change by a normal pull.
"""

from __future__ import annotations

import uuid
from datetime import date, timedelta
from typing import Any

from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.errors import AppError, NotFoundError
from app.infrastructure.database import utcnow
from app.modules.intelligence import safety
from app.modules.intelligence.models import AiActionProposal, AiMemory
from app.modules.intelligence.schemas import (
    ACTION_PAYLOADS,
    CreateGoal,
    CreateHabit,
    CreateMemory,
    CreateMilestone,
    CreateTask,
    RescheduleTask,
    UpdateTask,
)
from app.modules.sync.schemas import PushOperation
from app.modules.sync.service import SyncService

PROPOSAL_TTL = timedelta(hours=24)


class ProposalStateError(AppError):
    status_code = 409
    code = "proposal_not_pending"
    message = "This suggestion was already handled."


class ProposalExpiredError(AppError):
    status_code = 409
    code = "proposal_expired"
    message = "This suggestion has expired. Ask again for a fresh one."


class Rejected(Exception):
    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


class ActionService:
    def __init__(self, db: AsyncSession, user_id: uuid.UUID, today: date) -> None:
        self._db = db
        self._user_id = user_id
        self._today = today
        self._sync = SyncService(db, user_id)

    # ---- proposal ------------------------------------------------------------------------

    async def validate(self, action_type: str, raw: dict[str, Any]) -> dict[str, Any]:
        """Schema + ownership + business rules. Returns the stored payload or raises Rejected."""
        model = ACTION_PAYLOADS.get(action_type)
        if model is None:
            raise Rejected("unsupported_action")
        try:
            payload = model.model_validate(raw)
        except ValidationError as exc:
            raise Rejected("invalid_payload") from exc
        stored = payload.model_dump(mode="json")
        if isinstance(payload, UpdateTask | RescheduleTask):
            current = await self._sync.current("task", payload.task_id)
            if current is None or current.deleted:
                raise Rejected("unknown_entity")  # also covers other users' ids
            stored["base_version"] = current.version
        elif isinstance(payload, CreateMilestone):
            current = await self._sync.current("goal", payload.goal_id)
            if current is None or current.deleted:
                raise Rejected("unknown_entity")
        elif isinstance(payload, CreateMemory) and safety.is_sensitive(payload.content):
            raise Rejected("sensitive_memory")
        if (
            isinstance(payload, CreateTask | RescheduleTask)
            and payload.scheduled_date < self._today
        ):
            raise Rejected("date_in_past")
        return stored

    async def propose(
        self,
        action_type: str,
        summary: str,
        raw: dict[str, Any],
        *,
        conversation_id: uuid.UUID | None = None,
        review_id: uuid.UUID | None = None,
    ) -> AiActionProposal:
        payload = await self.validate(action_type, raw)
        proposal = AiActionProposal(
            user_id=self._user_id,
            conversation_id=conversation_id,
            review_id=review_id,
            action_type=action_type,
            payload=payload,
            summary=summary[:300],
            expires_at=utcnow() + PROPOSAL_TTL,
        )
        self._db.add(proposal)
        await self._db.flush()
        return proposal

    async def _get(self, proposal_id: uuid.UUID, *, lock: bool = False) -> AiActionProposal:
        stmt = select(AiActionProposal).where(
            AiActionProposal.id == proposal_id, AiActionProposal.user_id == self._user_id
        )
        if lock:
            stmt = stmt.with_for_update()
        proposal = (await self._db.execute(stmt)).scalar_one_or_none()
        if proposal is None:
            raise NotFoundError
        return proposal

    async def pending(self) -> list[AiActionProposal]:
        now = utcnow()
        rows = (
            await self._db.execute(
                select(AiActionProposal)
                .where(
                    AiActionProposal.user_id == self._user_id,
                    AiActionProposal.status == "pending",
                )
                .order_by(AiActionProposal.created_at.desc())
                .limit(50)
            )
        ).scalars()
        return [p for p in rows if p.expires_at > now]

    async def reject(self, proposal_id: uuid.UUID) -> AiActionProposal:
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status == "rejected":
            return proposal
        if proposal.status != "pending":
            raise ProposalStateError
        proposal.status = "rejected"
        proposal.decided_at = utcnow()
        await self._db.commit()
        return proposal

    # ---- confirmation ---------------------------------------------------------------------

    async def confirm(self, proposal_id: uuid.UUID) -> AiActionProposal:
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status == "confirmed":
            return proposal  # idempotent repeat
        if proposal.status != "pending":
            raise ProposalStateError
        if proposal.expires_at <= utcnow():
            proposal.status = "expired"
            proposal.decided_at = utcnow()
            await self._db.commit()
            raise ProposalExpiredError
        try:
            result = await self._execute(proposal)
        except Rejected as exc:
            proposal.status = "failed"
            proposal.result = {"reason": exc.reason}
        else:
            proposal.status = "confirmed"
            proposal.result = result
        proposal.decided_at = utcnow()
        await self._db.commit()
        return proposal

    def _id(self, proposal: AiActionProposal, label: str) -> uuid.UUID:
        return uuid.uuid5(proposal.id, label)

    async def _execute(self, proposal: AiActionProposal) -> dict[str, Any]:
        payload = proposal.payload
        now = utcnow().isoformat()
        ops: list[PushOperation] = []

        def op(entity_type: str, entity_id: uuid.UUID, data: dict[str, Any], base: int) -> None:
            ops.append(
                PushOperation(
                    operation_id=self._id(proposal, f"op{len(ops)}"),
                    entity_type=entity_type,
                    entity_id=entity_id,
                    op="upsert",
                    base_version=base,
                    data=data,
                )
            )

        kind = proposal.action_type
        if kind == "create_task":
            p = CreateTask.model_validate(payload)
            op(
                "task",
                self._id(proposal, "task"),
                {
                    "title": p.title,
                    "description": p.description,
                    "notes": None,
                    "scheduled_date": p.scheduled_date.isoformat(),
                    "start_minute": p.start_minute,
                    "end_minute": p.end_minute,
                    "priority": p.priority,
                    "category": p.category,
                    "status": "open",
                    "completed_at": None,
                    "created_at": now,
                    "updated_at": now,
                },
                0,
            )
        elif kind in ("update_task", "reschedule_task"):
            base = int(payload["base_version"])
            changes = {k: v for k, v in payload.items() if k != "base_version"}
            task_id = uuid.UUID(changes.pop("task_id"))
            current = await self._sync.current("task", task_id)
            if current is None or current.deleted or current.data is None:
                raise Rejected("unknown_entity")
            if current.version != base:
                raise Rejected("stale")
            data = dict(current.data)
            data.update({k: v for k, v in changes.items() if v is not None})
            data["updated_at"] = now
            op("task", task_id, data, base)
        elif kind == "create_goal":
            p = CreateGoal.model_validate(payload)
            goal_id = self._id(proposal, "goal")
            op(
                "goal",
                goal_id,
                {
                    "title": p.title,
                    "description": p.description,
                    "category": p.category,
                    "target_date": p.target_date.isoformat() if p.target_date else None,
                    "status": "active",
                    "completed_at": None,
                    "created_at": now,
                    "updated_at": now,
                },
                0,
            )
            for i, title in enumerate(p.milestones):
                op(
                    "milestone",
                    self._id(proposal, f"m{i}"),
                    self._milestone(goal_id, title, i, now),
                    0,
                )
        elif kind == "create_milestone":
            p = CreateMilestone.model_validate(payload)
            existing = [
                m
                for m in (await self._sync.export())["milestone"]
                if m["goal_id"] == str(p.goal_id)
            ]
            op(
                "milestone",
                self._id(proposal, "milestone"),
                self._milestone(p.goal_id, p.title, len(existing), now),
                0,
            )
        elif kind == "create_habit":
            p = CreateHabit.model_validate(payload)
            op(
                "habit",
                self._id(proposal, "habit"),
                {
                    "title": p.title,
                    "description": p.description,
                    "schedule_mask": p.schedule_mask,
                    "start_date": self._today.isoformat(),
                    "status": "active",
                    "created_at": now,
                    "updated_at": now,
                },
                0,
            )
        elif kind == "create_memory":
            p = CreateMemory.model_validate(payload)
            memory = AiMemory(
                id=self._id(proposal, "memory"),
                user_id=self._user_id,
                memory_type=p.memory_type,
                content=p.content,
                source="ai_proposal",
                source_reference=f"proposal:{proposal.id}",
                confidence="stated",
                user_confirmed=True,
            )
            existing_memory = await self._db.get(AiMemory, memory.id)
            if existing_memory is None:
                self._db.add(memory)
            return {"memory_id": str(memory.id)}
        else:
            raise Rejected("unsupported_action")

        response = await self._sync.push(ops)
        entities = []
        for o, r in zip(ops, response.results, strict=True):
            if r.status not in ("applied", "already_applied"):
                raise Rejected("stale" if r.status == "conflict" else r.reason or r.status)
            entities.append(
                {"entity_type": o.entity_type, "entity_id": str(o.entity_id), "version": r.version}
            )
        return {"entities": entities}

    @staticmethod
    def _milestone(goal_id: uuid.UUID, title: str, order: int, now: str) -> dict[str, Any]:
        return {
            "goal_id": str(goal_id),
            "title": title,
            "is_done": False,
            "completed_at": None,
            "sort_order": order,
            "created_at": now,
            "updated_at": now,
        }
