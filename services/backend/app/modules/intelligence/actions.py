"""AI action engine (docs/AI_ACTION_PROTOCOL.md).

PROPOSED → VALIDATED → PREVIEWED → (user confirms revision N) → EXECUTING → EXECUTED,
with REJECTED, EXPIRED, CONFLICT and FAILED. Guarantees, all in trusted code:

* Only registry action types that have a domain service exist; nothing deletes user data
  (except Undo of the action's own result) or touches account or security settings.
* Proposals are scoped to the user, expire after 24 h, and execute at most once.
* An edit creates a new revision; confirmation must name the validated revision, and the
  proposal is validated again against current data right before execution.
* Updates carry the entity's server version from proposal time; a newer version means
  CONFLICT (``stale``), never an overwrite. Other tasks are never moved to make room.
* Execution goes through ``SyncService.push`` (all-or-nothing, deterministic operation ids),
  so every device receives the change by a normal pull and retries cannot apply it twice.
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
from app.modules.intelligence.models import (
    ACTION_TYPES,
    UNAVAILABLE_ACTION_TYPES,
    AiActionProposal,
    AiMemory,
)
from app.modules.intelligence.schemas import (
    ACTION_PAYLOADS,
    CreateGoal,
    CreateHabit,
    CreateMemory,
    CreateMilestone,
    CreateTask,
)
from app.modules.sync.schemas import PushOperation
from app.modules.sync.service import SyncService

PROPOSAL_TTL = timedelta(hours=24)
DAY_START, DAY_END = 6 * 60, 22 * 60  # alternatives are searched in this window by default
SLOT_STEP = 15
TASK_UPDATES = ("update_task", "reschedule_task", "update_priority")
OPEN = ("proposed", "validated", "previewed", "conflict")

# Allowed transitions; anything else is a 409 (docs/AI_ACTION_PROTOCOL.md §2).
TRANSITIONS: dict[str, set[str]] = {
    "proposed": {"validated", "conflict", "rejected", "expired", "proposed"},
    "validated": {
        "previewed",
        "proposed",
        "validated",
        "conflict",
        "executing",
        "rejected",
        "expired",
    },
    "previewed": {"proposed", "validated", "conflict", "executing", "rejected", "expired"},
    "conflict": {"proposed", "validated", "conflict", "rejected", "expired"},
    "executing": {"executed", "failed", "conflict"},
    "executed": set(),
    "rejected": set(),
    "expired": set(),
    "failed": set(),
}


class ProposalStateError(AppError):
    status_code = 409
    code = "proposal_not_pending"
    message = "This suggestion was already handled."


class ProposalExpiredError(AppError):
    status_code = 409
    code = "proposal_expired"
    message = "This suggestion has expired. Ask again for a fresh one."


class ProposalNotValidatedError(AppError):
    status_code = 409
    code = "proposal_not_validated"
    message = "Check this suggestion again before confirming it."


class ProposalRevisionError(AppError):
    status_code = 409
    code = "proposal_revision_mismatch"
    message = "This suggestion changed. Review it again before confirming."


class ProposalInvalidError(AppError):
    status_code = 422
    code = "proposal_invalid"
    message = "These values can't be used for this suggestion."


class IdempotencyKeyReusedError(AppError):
    status_code = 409
    code = "idempotency_key_reused"
    message = "This confirmation key was already used for another suggestion."


class UndoUnavailableError(AppError):
    status_code = 409
    code = "undo_unavailable"
    message = "This change can't be undone."


class UndoConflictError(AppError):
    status_code = 409
    code = "undo_conflict"
    message = "This was changed after it was applied, so it can't be undone automatically."


class Rejected(Exception):
    """A suggestion that can never become a proposal (wrong type, invalid or unsafe payload)."""

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


def action_registry() -> list[dict[str, Any]]:
    return [{"action_type": t, "available": True} for t in ACTION_TYPES] + [
        {"action_type": t, "available": False} for t in UNAVAILABLE_ACTION_TYPES
    ]


def _move(proposal: AiActionProposal, to: str) -> None:
    if to not in TRANSITIONS[proposal.status]:
        raise ProposalStateError
    proposal.status = to


def _task_view(data: dict[str, Any]) -> dict[str, Any]:
    keys = ("title", "scheduled_date", "start_minute", "end_minute", "priority", "status")
    return {k: data.get(k) for k in keys}


class ActionService:
    def __init__(
        self,
        db: AsyncSession,
        user_id: uuid.UUID,
        today: date,
        *,
        now_minute: int | None = None,
    ) -> None:
        self._db = db
        self._user_id = user_id
        self._today = today
        self._now_minute = now_minute
        self._sync = SyncService(db, user_id)

    # ---- validation -------------------------------------------------------------------------

    def _schema(self, action_type: str, raw: dict[str, Any]) -> dict[str, Any]:
        """Hard checks: registry, schema, safety. Failure means the payload can never run."""
        if action_type in UNAVAILABLE_ACTION_TYPES:
            raise Rejected("action_unavailable")
        model = ACTION_PAYLOADS.get(action_type)
        if model is None:
            raise Rejected("unsupported_action")
        try:
            payload = model.model_validate(raw)
        except ValidationError as exc:
            raise Rejected("invalid_payload") from exc
        if isinstance(payload, CreateMemory) and safety.is_sensitive(payload.content):
            raise Rejected("sensitive_memory")
        return payload.model_dump(mode="json")

    async def _check(
        self,
        action_type: str,
        payload: dict[str, Any],
        *,
        window: list[int] | None = None,
    ) -> dict[str, Any]:
        """Soft checks against current data. Returns the validation record; issues mean
        CONFLICT (the user can edit), never a silent change to anything else."""
        issues: list[dict[str, Any]] = []
        current_view: dict[str, Any] | None = None
        alternatives: list[dict[str, int]] = []
        task_id = payload.get("task_id")
        if action_type in TASK_UPDATES:
            current = await self._sync.current("task", uuid.UUID(task_id))
            if current is None or current.deleted or current.data is None:
                issues.append({"code": "entity_deleted"})
            else:
                current_view = {**_task_view(current.data), "version": current.version}
                if current.version != payload.get("base_version"):
                    issues.append({"code": "stale"})
        elif action_type == "create_milestone":
            goal = await self._sync.current("goal", uuid.UUID(payload["goal_id"]))
            if goal is None or goal.deleted:
                issues.append({"code": "entity_deleted"})

        scheduled = payload.get("scheduled_date")
        if action_type in ("create_task", "reschedule_task") and scheduled:
            day = date.fromisoformat(scheduled)
            start, end = payload["start_minute"], payload.get("end_minute")
            if day < self._today or (
                day == self._today and self._now_minute is not None and start < self._now_minute
            ):
                issues.append({"code": "in_past"})
            tasks = [
                t
                for t in (await self._sync.export())["task"]
                if t["scheduled_date"] == scheduled and t["id"] != task_id
            ]
            if action_type == "create_task" and any(
                t["title"].strip().lower() == payload["title"].strip().lower() for t in tasks
            ):
                issues.append({"code": "duplicate"})
            busy = [
                (t["start_minute"], t["end_minute"], t["title"])
                for t in tasks
                if t.get("end_minute") is not None
            ]
            if end is not None:
                overlaps = [b for b in busy if b[0] < end and start < b[1]]
                if overlaps:
                    issues.append(
                        {
                            "code": "overlap",
                            "with": [
                                {"title": o[2], "start_minute": o[0], "end_minute": o[1]}
                                for o in overlaps[:5]
                            ],
                        }
                    )
                    alternatives = self._free_slots(day, end - start, start, busy, window)
            if window and (start < window[0] or (end or start) > window[1]):
                issues.append({"code": "outside_availability"})
        record: dict[str, Any] = {
            "ok": not issues,
            "issues": issues,
            "alternatives": alternatives,
            "checked_at": utcnow().isoformat(),
        }
        if current_view is not None:
            record["current"] = current_view
        if window:
            record["window"] = window
        return record

    def _free_slots(
        self,
        day: date,
        duration: int,
        wanted: int,
        busy: list[tuple[int, int, str]],
        window: list[int] | None,
    ) -> list[dict[str, int]]:
        """Up to three free slots of the same length on the same day, nearest to the wanted
        start. Existing tasks are never moved to make room."""
        lo, hi = (window[0], window[1]) if window else (DAY_START, DAY_END)
        if day == self._today and self._now_minute is not None:
            lo = max(lo, -(-self._now_minute // SLOT_STEP) * SLOT_STEP)
        slots = [
            s
            for s in range(lo, hi - duration + 1, SLOT_STEP)
            if not any(b[0] < s + duration and s < b[1] for b in busy)
        ]
        slots.sort(key=lambda s: abs(s - wanted))
        return [{"start_minute": s, "end_minute": s + duration} for s in sorted(slots[:3])]

    # ---- proposal -------------------------------------------------------------------------

    async def propose(
        self,
        action_type: str,
        summary: str,
        raw: dict[str, Any],
        *,
        explanation: str | None = None,
        evidence: list[str] | None = None,
        window: list[int] | None = None,
        conversation_id: uuid.UUID | None = None,
        review_id: uuid.UUID | None = None,
    ) -> AiActionProposal:
        payload = self._schema(action_type, raw)
        scheduled = payload.get("scheduled_date")
        if scheduled and date.fromisoformat(scheduled) < self._today:
            raise Rejected("date_in_past")  # never offered; later expiry is a soft "in_past"
        if action_type in TASK_UPDATES or action_type == "create_milestone":
            entity = "goal" if action_type == "create_milestone" else "task"
            key = "goal_id" if entity == "goal" else "task_id"
            current = await self._sync.current(entity, uuid.UUID(payload[key]))
            if current is None or current.deleted:
                raise Rejected("unknown_entity")  # also covers other users' ids
            if entity == "task":
                payload["base_version"] = current.version
        validation = await self._check(action_type, payload, window=window)
        proposal = AiActionProposal(
            user_id=self._user_id,
            conversation_id=conversation_id,
            review_id=review_id,
            action_type=action_type,
            payload=payload,
            summary=summary[:300],
            explanation=explanation[:500] if explanation else None,
            evidence=[e[:200] for e in (evidence or [])[:5]],
            status="validated" if validation["ok"] else "conflict",
            revision=1,
            validated_revision=1 if validation["ok"] else None,
            validation=validation,
            edited=False,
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

    async def _expire_if_due(self, proposal: AiActionProposal) -> None:
        if proposal.status in OPEN and proposal.expires_at <= utcnow():
            _move(proposal, "expired")
            proposal.decided_at = utcnow()
            await self._db.commit()
            raise ProposalExpiredError

    async def pending(self) -> list[AiActionProposal]:
        now = utcnow()
        rows = (
            await self._db.execute(
                select(AiActionProposal)
                .where(
                    AiActionProposal.user_id == self._user_id,
                    AiActionProposal.status.in_(OPEN),
                )
                .order_by(AiActionProposal.created_at.desc())
                .limit(50)
            )
        ).scalars()
        return [p for p in rows if p.expires_at > now]

    async def get(self, proposal_id: uuid.UUID) -> AiActionProposal:
        """Reading a validated proposal for display marks it PREVIEWED."""
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status in OPEN and proposal.expires_at <= utcnow():
            _move(proposal, "expired")
            await self._db.commit()
        elif proposal.status == "validated":
            _move(proposal, "previewed")
            await self._db.commit()
        return proposal

    async def edit(self, proposal_id: uuid.UUID, changes: dict[str, Any]) -> AiActionProposal:
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status not in OPEN:
            raise ProposalStateError
        await self._expire_if_due(proposal)
        old = {k: v for k, v in proposal.payload.items() if k != "base_version"}
        merged = {**old, **{k: v for k, v in changes.items() if k != "base_version"}}
        for key in ("task_id", "goal_id"):
            if key in old and str(merged.get(key)) != str(old[key]):
                raise ProposalInvalidError(code="proposal_target_changed")
        try:
            payload = self._schema(proposal.action_type, merged)
        except Rejected as exc:
            raise ProposalInvalidError(
                code="proposal_sensitive_memory" if exc.reason == "sensitive_memory" else None
            ) from exc
        if "base_version" in proposal.payload:
            payload["base_version"] = proposal.payload["base_version"]
        if payload == proposal.payload:
            return proposal
        if proposal.original_payload is None:
            proposal.original_payload = proposal.payload
        proposal.payload = payload
        proposal.revision += 1
        proposal.edited = True
        proposal.validated_revision = None
        window = (proposal.validation or {}).get("window")
        proposal.validation = {"window": window} if window else None
        _move(proposal, "proposed")
        await self._db.commit()
        return proposal

    async def validate(self, proposal_id: uuid.UUID) -> AiActionProposal:
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status not in OPEN:
            raise ProposalStateError
        await self._expire_if_due(proposal)
        await self._revalidate(proposal)
        await self._db.commit()
        return proposal

    async def _revalidate(self, proposal: AiActionProposal) -> bool:
        window = (proposal.validation or {}).get("window")
        record = await self._check(proposal.action_type, proposal.payload, window=window)
        proposal.validation = record
        if record["ok"]:
            _move(proposal, "validated")
            proposal.validated_revision = proposal.revision
        else:
            _move(proposal, "conflict")
            proposal.validated_revision = None
        return bool(record["ok"])

    async def reject(self, proposal_id: uuid.UUID) -> AiActionProposal:
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status == "rejected":
            return proposal
        if proposal.status not in OPEN:
            raise ProposalStateError
        _move(proposal, "rejected")
        proposal.decided_at = utcnow()
        await self._db.commit()
        return proposal

    # ---- confirmation ---------------------------------------------------------------------

    async def confirm(
        self, proposal_id: uuid.UUID, revision: int, idempotency_key: str
    ) -> AiActionProposal:
        reused = (
            await self._db.execute(
                select(AiActionProposal.id).where(
                    AiActionProposal.user_id == self._user_id,
                    AiActionProposal.idempotency_key == idempotency_key,
                )
            )
        ).scalar_one_or_none()
        if reused is not None and reused != proposal_id:
            raise IdempotencyKeyReusedError
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status == "executed":
            return proposal  # a repeat (same or new key) never executes twice
        if proposal.status != "executing":  # "executing" = interrupted run: resume it
            if proposal.status in ("proposed", "conflict"):
                raise ProposalNotValidatedError
            if proposal.status not in ("validated", "previewed"):
                raise ProposalStateError
            if revision != proposal.revision or proposal.validated_revision != proposal.revision:
                raise ProposalRevisionError
            await self._expire_if_due(proposal)
            if not await self._revalidate(proposal):  # data may have changed since
                await self._db.commit()
                return proposal
            proposal.idempotency_key = idempotency_key
            _move(proposal, "executing")
            proposal.decided_at = utcnow()
        try:
            result, undo = await self._execute(proposal)
        except Rejected as exc:
            _move(proposal, "conflict" if exc.reason == "stale" else "failed")
            proposal.result = {"reason": exc.reason}
            proposal.validated_revision = None
        else:
            _move(proposal, "executed")
            proposal.result = result
            proposal.undo = undo
            proposal.executed_at = utcnow()
        await self._db.commit()
        return proposal

    async def confirm_batch(
        self, items: list[tuple[uuid.UUID, int]], idempotency_key: str
    ) -> list[dict[str, Any]]:
        """Each item is confirmed on its own; one failure never hides or undoes another."""
        out: list[dict[str, Any]] = []
        seen: set[uuid.UUID] = set()
        for index, (proposal_id, revision) in enumerate(items):
            if proposal_id in seen:
                out.append({"id": proposal_id, "ok": False, "error": "duplicate_item"})
                continue
            seen.add(proposal_id)
            try:
                p = await self.confirm(proposal_id, revision, f"{idempotency_key}-{index}")
            except AppError as exc:  # raised before anything was written for this item
                out.append({"id": proposal_id, "ok": False, "error": exc.code})
            else:
                out.append(
                    {
                        "id": proposal_id,
                        "ok": p.status == "executed",
                        "status": p.status,
                        "error": None if p.status == "executed" else p.status,
                        "proposal": p,
                    }
                )
        return out

    # ---- execution ------------------------------------------------------------------------

    def _id(self, proposal: AiActionProposal, label: str) -> uuid.UUID:
        return uuid.uuid5(proposal.id, label)

    async def _execute(
        self, proposal: AiActionProposal
    ) -> tuple[dict[str, Any], list[dict[str, Any]]]:
        payload = proposal.payload
        now = utcnow().isoformat()
        ops: list[PushOperation] = []
        undo: list[dict[str, Any]] = []

        def op(
            entity_type: str,
            entity_id: uuid.UUID,
            data: dict[str, Any],
            base: int,
            previous: dict[str, Any] | None,
        ) -> None:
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
            undo.append(
                {"entity_type": entity_type, "entity_id": str(entity_id), "previous": previous}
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
                None,
            )
        elif kind in TASK_UPDATES:
            base = int(payload["base_version"])
            changes = {k: v for k, v in payload.items() if k not in ("base_version", "task_id")}
            task_id = uuid.UUID(payload["task_id"])
            current = await self._sync.current("task", task_id)
            if current is None or current.deleted or current.data is None:
                raise Rejected("unknown_entity")
            if current.version != base:
                raise Rejected("stale")
            data = dict(current.data)
            if kind == "reschedule_task":
                data.update(
                    {k: changes[k] for k in ("scheduled_date", "start_minute", "end_minute")}
                )
            elif kind == "update_priority":
                data["priority"] = changes["priority"]
            else:  # update_task: only the fields the suggestion sets
                data.update({k: v for k, v in changes.items() if v is not None})
            data["updated_at"] = now
            op("task", task_id, data, base, dict(current.data))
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
                None,
            )
            for i, title in enumerate(p.milestones):
                op(
                    "milestone",
                    self._id(proposal, f"m{i}"),
                    self._milestone(goal_id, title, i, now),
                    0,
                    None,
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
                None,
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
                None,
            )
        elif kind == "create_memory":
            p = CreateMemory.model_validate(payload)
            memory_id = self._id(proposal, "memory")
            if await self._db.get(AiMemory, memory_id) is None:
                self._db.add(
                    AiMemory(
                        id=memory_id,
                        user_id=self._user_id,
                        memory_type=p.memory_type,
                        content=p.content,
                        source="ai_proposal",
                        source_reference=f"proposal:{proposal.id}",
                        confidence="stated",
                        user_confirmed=True,
                    )
                )
            return {"memory_id": str(memory_id)}, [
                {"entity_type": "memory", "entity_id": str(memory_id)}
            ]
        else:
            raise Rejected("unsupported_action")

        response = await self._sync.push(ops, all_or_nothing=True)
        entities = []
        for o, r, u in zip(ops, response.results, undo, strict=True):
            if r.status not in ("applied", "already_applied"):
                raise Rejected("stale" if r.status == "conflict" else r.reason or r.status)
            entities.append(
                {"entity_type": o.entity_type, "entity_id": str(o.entity_id), "version": r.version}
            )
            u["version"] = r.version
        return {"entities": entities}, undo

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

    # ---- undo -----------------------------------------------------------------------------

    async def undo(self, proposal_id: uuid.UUID) -> AiActionProposal:
        """Reverses an executed action only if nothing changed it since: created entities are
        deleted, updated ones get their previous values back, through sync (new versions)."""
        proposal = await self._get(proposal_id, lock=True)
        if proposal.status != "executed" or not proposal.undo:
            raise UndoUnavailableError
        if proposal.undone_at is not None:
            return proposal
        if proposal.action_type == "create_memory":
            memory = await self._db.get(AiMemory, uuid.UUID(proposal.undo[0]["entity_id"]))
            if memory is not None and memory.user_id == self._user_id:
                await self._db.delete(memory)
            proposal.undone_at = utcnow()
            await self._db.commit()
            return proposal
        ops: list[PushOperation] = []
        # Reverse order: milestones before their goal.
        for i, u in enumerate(reversed(proposal.undo)):
            current = await self._sync.current(u["entity_type"], uuid.UUID(u["entity_id"]))
            if current is None or current.deleted or current.version != u["version"]:
                raise UndoConflictError
            previous = u["previous"]
            ops.append(
                PushOperation(
                    operation_id=self._id(proposal, f"undo{i}"),
                    entity_type=u["entity_type"],
                    entity_id=uuid.UUID(u["entity_id"]),
                    op="delete" if previous is None else "upsert",
                    base_version=u["version"],
                    data=None
                    if previous is None
                    else {**previous, "updated_at": utcnow().isoformat()},
                )
            )
        response = await self._sync.push(ops, all_or_nothing=True)
        if any(r.status not in ("applied", "already_applied") for r in response.results):
            raise UndoConflictError
        proposal.undone_at = utcnow()
        await self._db.commit()
        return proposal

    # ---- outcomes -------------------------------------------------------------------------

    async def outcomes(self, days: int = 90) -> dict[str, int]:
        """What happened to suggestions (docs/AI_ACTION_PROTOCOL.md §8). Counts only; acceptance
        is not treated as proof that a suggestion helped."""
        since = utcnow() - timedelta(days=days)
        rows = list(
            (
                await self._db.execute(
                    select(AiActionProposal).where(
                        AiActionProposal.user_id == self._user_id,
                        AiActionProposal.created_at >= since,
                    )
                )
            ).scalars()
        )
        completed = rescheduled = 0
        for p in rows:
            if (
                p.status != "executed"
                or p.undone_at
                or p.action_type
                not in (
                    "create_task",
                    "reschedule_task",
                )
            ):
                continue
            entity = (p.result or {}).get("entities", [{}])[0]
            current = await self._sync.current("task", uuid.UUID(entity["entity_id"]))
            if current is None or current.deleted or current.data is None:
                continue
            if current.data.get("status") == "completed":
                completed += 1
            planned = (p.payload.get("scheduled_date"), p.payload.get("start_minute"))
            if (current.data.get("scheduled_date"), current.data.get("start_minute")) != planned:
                rescheduled += 1
        return {
            "proposed": len(rows),
            "executed": sum(p.status == "executed" for p in rows),
            "edited_before_execution": sum(p.status == "executed" and p.edited for p in rows),
            "rejected": sum(p.status == "rejected" for p in rows),
            "expired": sum(p.status == "expired" for p in rows),
            "conflict_or_failed": sum(p.status in ("conflict", "failed") for p in rows),
            "undone": sum(p.undone_at is not None for p in rows),
            "tasks_completed_after": completed,
            "tasks_rescheduled_again": rescheduled,
        }
