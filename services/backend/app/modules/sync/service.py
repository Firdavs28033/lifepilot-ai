"""Push/pull synchronization (docs/SYNC_PROTOCOL.md, docs/CONFLICT_RESOLUTION.md).

Every query is scoped by the authenticated ``user_id``; client-supplied ids are only ever
used together with it. Logs contain operation counts and outcome codes, never content.
"""

from __future__ import annotations

import uuid
from datetime import datetime, timedelta
from typing import Any

from pydantic import ValidationError
from sqlalchemy import delete, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.errors import AppError
from app.core.logging import get_logger
from app.infrastructure.database import utcnow
from app.modules.goals.sync import GOAL_HANDLER, MILESTONE_HANDLER
from app.modules.habits.sync import HABIT_HANDLER, HABIT_RECORD_HANDLER
from app.modules.planner.sync import TASK_HANDLER
from app.modules.sync.base import EntityData, EntityHandler
from app.modules.sync.models import SyncOperation, SyncUserState
from app.modules.sync.schemas import (
    Change,
    OperationResult,
    PullResponse,
    PushOperation,
    PushResponse,
    ServerState,
)

logger = get_logger(__name__)

# Parents before children (pull ordering does not depend on this; deletes cascade through it).
HANDLERS: dict[str, EntityHandler] = {
    h.entity_type: h
    for h in (TASK_HANDLER, GOAL_HANDLER, MILESTONE_HANDLER, HABIT_HANDLER, HABIT_RECORD_HANDLER)
}

RETENTION = timedelta(days=90)


class CursorExpiredError(AppError):
    status_code = 410
    code = "cursor_expired"
    message = "The sync cursor is too old. A full resynchronization is required."


class _Outcome(Exception):
    """Ends processing of one operation with a non-applied result."""

    def __init__(self, result: OperationResult) -> None:
        super().__init__(result.status)
        self.result = result


def _server_state(handler: EntityHandler, row: Any | None) -> ServerState | None:
    if row is None:
        return None
    deleted = row.deleted_at is not None
    return ServerState(
        version=row.server_version, deleted=deleted, data=None if deleted else handler.to_data(row)
    )


class SyncService:
    def __init__(self, db: AsyncSession, user_id: uuid.UUID) -> None:
        self._db = db
        self._user_id = user_id
        self._state: SyncUserState | None = None

    # ---- revisions --------------------------------------------------------------------

    async def _lock_state(self) -> SyncUserState:
        """Row lock held until commit: one writer per user, revisions committed in order."""
        stmt = select(SyncUserState).where(SyncUserState.user_id == self._user_id).with_for_update()
        state = (await self._db.execute(stmt)).scalar_one_or_none()
        if state is None:
            try:
                async with self._db.begin_nested():
                    self._db.add(SyncUserState(user_id=self._user_id, last_revision=0))
            except IntegrityError:
                pass  # created concurrently; lock the existing row below
            state = (await self._db.execute(stmt)).scalar_one()
        return state

    def _next_revision(self) -> int:
        assert self._state is not None  # noqa: S101 - set by push()
        self._state.last_revision += 1
        return self._state.last_revision

    async def _get(self, handler: EntityHandler, entity_id: uuid.UUID) -> Any | None:
        return await self._db.get(handler.model, (self._user_id, entity_id))

    # ---- push ---------------------------------------------------------------------------

    async def push(
        self, operations: list[PushOperation], *, all_or_nothing: bool = False
    ) -> PushResponse:
        """Applies operations under the per-user lock and commits.

        ``all_or_nothing`` (used by confirmed AI actions): if any operation is not applied, none
        of them is kept; the results still say which one failed and why.
        """
        self._state = await self._lock_state()
        results: list[OperationResult] = []
        batch = await self._db.begin_nested() if all_or_nothing else None
        for op in operations:
            try:
                async with self._db.begin_nested():
                    results.append(await self._apply(op))
            except _Outcome as outcome:
                results.append(outcome.result)
            except IntegrityError:
                # A database constraint the schema could not express (e.g. same habit/day
                # under another id). Nothing of this operation was written (savepoint).
                results.append(_result(op, "rejected", reason="constraint"))
        if batch is not None:
            if all(r.status in ("applied", "already_applied") for r in results):
                await batch.commit()
            else:
                await batch.rollback()
                await self._db.refresh(self._state)
        await self._db.commit()
        counts: dict[str, int] = {}
        for r in results:
            counts[r.status] = counts.get(r.status, 0) + 1
        logger.info("sync_push", operations=len(operations), **counts)
        return PushResponse(results=results, server_revision=self._state.last_revision)

    async def _apply(self, op: PushOperation) -> OperationResult:
        previous = await self._db.get(SyncOperation, (self._user_id, op.operation_id))
        if previous is not None:
            return _result(op, "already_applied", version=previous.version)
        handler = HANDLERS.get(op.entity_type)
        if handler is None:
            raise _Outcome(_result(op, "rejected", reason="unknown_entity"))
        row = await self._get(handler, op.entity_id)
        if op.op == "delete":
            version = await self._delete(handler, op, row)
        else:
            version = await self._upsert(handler, op, row)
        self._db.add(
            SyncOperation(
                user_id=self._user_id,
                operation_id=op.operation_id,
                entity_type=op.entity_type,
                entity_id=op.entity_id,
                version=version,
            )
        )
        await self._db.flush()
        return _result(op, "applied", version=version)

    async def _upsert(self, handler: EntityHandler, op: PushOperation, row: Any | None) -> int:
        try:
            data = handler.schema.model_validate(op.data or {})
        except ValidationError as exc:
            raise _Outcome(_result(op, "rejected", reason="invalid_data")) from exc
        if handler.id_check is not None and not handler.id_check(op.entity_id, data):
            raise _Outcome(_result(op, "rejected", reason="invalid_id"))
        await self._check_parent(handler, op, data)

        if row is None:
            if op.base_version != 0:
                raise _Outcome(_conflict(op, "deleted", handler, None))
            row = handler.model(user_id=self._user_id, id=op.entity_id)
            handler.write(row, data)
            row.server_version = self._next_revision()
            self._db.add(row)
            await self._db.flush()
            return row.server_version

        if row.deleted_at is not None:
            if op.base_version != row.server_version:
                raise _Outcome(_conflict(op, "deleted", handler, row))
            row.deleted_at = None  # restore: the device knew about the deletion
        elif op.base_version != row.server_version:
            if handler.same(row, data):
                return row.server_version  # concurrent identical edit: auto-merge
            reason = "exists" if op.base_version == 0 else "version_mismatch"
            raise _Outcome(_conflict(op, reason, handler, row))
        handler.write(row, data)
        row.server_version = self._next_revision()
        row.updated_at = utcnow()
        await self._db.flush()
        return row.server_version

    async def _check_parent(self, handler: EntityHandler, op: PushOperation, data: EntityData):
        if handler.parent is None:
            return
        parent_handler = HANDLERS[handler.parent.entity_type]
        parent = await self._get(parent_handler, getattr(data, handler.parent.field))
        if parent is None:
            raise _Outcome(_result(op, "retry", reason="parent_missing"))
        if parent.deleted_at is not None:
            raise _Outcome(_result(op, "conflict", reason="parent_deleted"))

    async def _delete(self, handler: EntityHandler, op: PushOperation, row: Any | None) -> int:
        if row is None:
            return 0  # never stored: nothing to delete
        if row.deleted_at is not None:
            return row.server_version  # idempotent repeated deletion
        if op.base_version != row.server_version:
            raise _Outcome(_conflict(op, "version_mismatch", handler, row))
        now = utcnow()
        for child in handler.children:
            child_handler = HANDLERS[child.entity_type]
            model = child_handler.model
            children = (
                await self._db.execute(
                    select(model)
                    .where(
                        model.user_id == self._user_id,
                        getattr(model, child.field) == row.id,
                        model.deleted_at.is_(None),
                    )
                    .order_by(model.id)
                )
            ).scalars()
            for c in children:
                c.deleted_at = now
                c.server_version = self._next_revision()
        row.deleted_at = now
        row.server_version = self._next_revision()
        row.updated_at = now
        await self._db.flush()
        return row.server_version

    # ---- pull ---------------------------------------------------------------------------

    async def pull(self, cursor: int, limit: int) -> PullResponse:
        state = await self._db.get(SyncUserState, self._user_id)
        revision = state.last_revision if state else 0
        if state is not None and 0 < cursor < state.tombstone_floor:
            raise CursorExpiredError
        rows: list[tuple[int, EntityHandler, Any]] = []
        for handler in HANDLERS.values():
            model = handler.model
            found = (
                await self._db.execute(
                    select(model)
                    .where(model.user_id == self._user_id, model.server_version > cursor)
                    .order_by(model.server_version)
                    .limit(limit + 1)
                )
            ).scalars()
            rows.extend((r.server_version, handler, r) for r in found)
        rows.sort(key=lambda item: item[0])
        page = rows[:limit]
        changes = [
            Change(
                entity_type=h.entity_type,
                entity_id=r.id,
                version=v,
                deleted=r.deleted_at is not None,
                data=None if r.deleted_at is not None else h.to_data(r),
            )
            for v, h, r in page
        ]
        return PullResponse(
            changes=changes,
            next_cursor=page[-1][0] if page else cursor,
            has_more=len(rows) > limit,
            server_revision=revision,
        )

    # ---- read helpers for other modules -----------------------------------------------------

    async def current(self, entity_type: str, entity_id: uuid.UUID) -> ServerState | None:
        """The user's current version of one entity (None if it never existed)."""
        handler = HANDLERS.get(entity_type)
        if handler is None:
            return None
        return _server_state(handler, await self._get(handler, entity_id))

    async def last_change(self) -> tuple[int, datetime | None]:
        """(latest revision, when it was written) — how fresh the server copy is."""
        state = await self._db.get(SyncUserState, self._user_id)
        return (state.last_revision, state.updated_at) if state else (0, None)

    # ---- export and retention -------------------------------------------------------------

    async def export(self) -> dict[str, list[dict[str, Any]]]:
        """Live (not deleted) life data of this user, for the account export."""
        out: dict[str, list[dict[str, Any]]] = {}
        for handler in HANDLERS.values():
            model = handler.model
            rows = (
                await self._db.execute(
                    select(model)
                    .where(model.user_id == self._user_id, model.deleted_at.is_(None))
                    .order_by(model.server_version)
                )
            ).scalars()
            out[handler.entity_type] = [{"id": str(r.id), **handler.to_data(r)} for r in rows]
        return out

    async def purge_tombstones(self, older_than: timedelta = RETENTION) -> int:
        """Removes tombstones and operation records past retention; raises the floor so
        clients with older cursors fully resync. Not scheduled yet (documented)."""
        self._state = await self._lock_state()
        cutoff = utcnow() - older_than
        purged = 0
        floor = self._state.tombstone_floor
        # Children first (composite foreign keys).
        for handler in reversed(list(HANDLERS.values())):
            model = handler.model
            old = list(
                (
                    await self._db.execute(
                        select(model.id, model.server_version).where(
                            model.user_id == self._user_id,
                            model.deleted_at.is_not(None),
                            model.deleted_at < cutoff,
                        )
                    )
                ).all()
            )
            if not old:
                continue
            floor = max(floor, *(v for _, v in old))
            await self._db.execute(
                delete(model).where(
                    model.user_id == self._user_id, model.id.in_([i for i, _ in old])
                )
            )
            purged += len(old)
        await self._db.execute(
            delete(SyncOperation).where(
                SyncOperation.user_id == self._user_id, SyncOperation.created_at < cutoff
            )
        )
        await self._db.execute(
            update(SyncUserState)
            .where(SyncUserState.user_id == self._user_id)
            .values(tombstone_floor=floor)
        )
        await self._db.commit()
        return purged


def _result(op: PushOperation, status: str, **kwargs: Any) -> OperationResult:
    return OperationResult(operation_id=op.operation_id, status=status, **kwargs)  # type: ignore[arg-type]


def _conflict(op: PushOperation, reason: str, handler: EntityHandler, row: Any | None):
    return _result(op, "conflict", reason=reason, server=_server_state(handler, row))
