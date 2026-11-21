"""Health probes.

- ``/health/live``  - process is up. Never touches external services.
- ``/health/ready`` - required dependencies answer within a bounded timeout.

Responses are intentionally minimal: no hostnames, versions, connection
strings or exception messages are exposed.
"""

from __future__ import annotations

import asyncio
from collections.abc import Awaitable, Callable
from typing import Literal

from fastapi import APIRouter, Request, Response, status
from pydantic import BaseModel

from app.core.logging import get_logger

logger = get_logger(__name__)
router = APIRouter(prefix="/health", tags=["health"])

ReadinessCheck = Callable[[], Awaitable[None]]
CheckStatus = Literal["ok", "unavailable"]


class LiveResponse(BaseModel):
    status: Literal["ok"] = "ok"


class ReadyResponse(BaseModel):
    status: Literal["ready", "not_ready"]
    checks: dict[str, CheckStatus]


async def _run_check(name: str, check: ReadinessCheck, budget_s: float) -> CheckStatus:
    try:
        async with asyncio.timeout(budget_s):
            await check()
    except TimeoutError:
        logger.warning("readiness_check_timeout", check=name, budget_s=budget_s)
        return "unavailable"
    except Exception as exc:  # any failure means "not ready"
        # Log only the exception type: messages can contain hosts or credentials.
        logger.warning("readiness_check_failed", check=name, exc_type=type(exc).__name__)
        return "unavailable"
    return "ok"


@router.get("/live", response_model=LiveResponse, summary="Liveness probe")
async def live() -> LiveResponse:
    return LiveResponse()


@router.get(
    "/ready",
    response_model=ReadyResponse,
    summary="Readiness probe",
    responses={503: {"model": ReadyResponse}},
)
async def ready(request: Request, response: Response) -> ReadyResponse:
    checks: dict[str, ReadinessCheck] = request.app.state.readiness_checks
    timeout: float = request.app.state.readiness_timeout

    names = list(checks)
    results = await asyncio.gather(*(_run_check(n, checks[n], timeout) for n in names))
    outcome: dict[str, CheckStatus] = dict(zip(names, results, strict=True))

    is_ready = all(result == "ok" for result in outcome.values())
    if not is_ready:
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
    return ReadyResponse(status="ready" if is_ready else "not_ready", checks=outcome)
