"""Sync endpoints. Ownership comes only from the verified access token."""

from __future__ import annotations

from typing import Annotated, Any

from fastapi import APIRouter, Depends, Query, Request

from app.api.deps import CurrentPrincipal, DbSession, Limits, no_store
from app.core.errors import AppError, ErrorResponse
from app.modules.sync.schemas import (
    DEFAULT_PULL_LIMIT,
    MAX_BODY_BYTES,
    MAX_PULL_LIMIT,
    PullResponse,
    PushRequest,
    PushResponse,
)
from app.modules.sync.service import SyncService


class PayloadTooLargeError(AppError):
    status_code = 413
    code = "payload_too_large"
    message = "The request is too large."


async def _limit_body(request: Request) -> None:
    declared = request.headers.get("content-length")
    if declared is not None and declared.isdigit() and int(declared) > MAX_BODY_BYTES:
        raise PayloadTooLargeError
    if len(await request.body()) > MAX_BODY_BYTES:
        raise PayloadTooLargeError


_errors: dict[int | str, dict[str, Any]] = {
    code: {"model": ErrorResponse} for code in (401, 403, 410, 413, 422, 429, 503)
}

router = APIRouter(
    prefix="/sync", tags=["sync"], dependencies=[Depends(no_store)], responses=_errors
)


@router.post("/push", dependencies=[Depends(_limit_body)])
async def push(
    body: PushRequest, principal: CurrentPrincipal, db: DbSession, limit: Limits
) -> PushResponse:
    await limit("sync_push_user", str(principal.user.id))
    return await SyncService(db, principal.user.id).push(body.operations)


@router.get("/pull")
async def pull(
    principal: CurrentPrincipal,
    db: DbSession,
    limit: Limits,
    cursor: Annotated[int, Query(ge=0)] = 0,
    page_size: Annotated[int, Query(alias="limit", ge=1, le=MAX_PULL_LIMIT)] = DEFAULT_PULL_LIMIT,
) -> PullResponse:
    await limit("sync_pull_user", str(principal.user.id))
    return await SyncService(db, principal.user.id).pull(cursor, page_size)
