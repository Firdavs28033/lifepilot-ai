"""Usage limits and cost accounting (docs/AI_COST_CONTROL.md).

Checked before every provider call:
1. per-user daily and monthly request quotas (requests that reached the provider count),
2. the deployment-wide daily spending budget (estimated from configured pricing),
3. one concurrent AI request per user (per process).
Every provider call is recorded as an `AiUsageEvent` (tokens, estimated cost, status, latency;
never content). Non-AI features never depend on any of this.
"""

from __future__ import annotations

import uuid
from datetime import datetime, timedelta

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.errors import AppError
from app.core.logging import get_logger
from app.infrastructure.database import utcnow
from app.modules.intelligence.models import AiUsageEvent

logger = get_logger(__name__)

COUNTED_STATUSES = ("ok", "invalid_output", "refused", "timeout", "error")


class AiQuotaError(AppError):
    status_code = 429
    code = "ai_quota_exceeded"
    message = "You have reached your AI usage limit for now. Everything else keeps working."


class AiBudgetError(AppError):
    status_code = 503
    code = "ai_budget_exhausted"
    message = "AI features are paused for today. Everything else keeps working."


class AiBusyError(AppError):
    status_code = 429
    code = "ai_busy"
    message = "Another AI request is still running. Please wait for it to finish."


def _day_start(now: datetime) -> datetime:
    return now.replace(hour=0, minute=0, second=0, microsecond=0)


class UsageGuard:
    def __init__(self, db: AsyncSession, settings: Settings, inflight: set[uuid.UUID]) -> None:
        self._db = db
        self._settings = settings
        self._inflight = inflight

    async def _count(self, user_id: uuid.UUID, since: datetime) -> int:
        stmt = select(func.count()).where(
            AiUsageEvent.user_id == user_id,
            AiUsageEvent.created_at >= since,
            AiUsageEvent.request_status.in_(COUNTED_STATUSES),
        )
        return int((await self._db.execute(stmt)).scalar_one())

    async def spent_today(self) -> float:
        stmt = select(func.coalesce(func.sum(AiUsageEvent.estimated_cost), 0)).where(
            AiUsageEvent.created_at >= _day_start(utcnow())
        )
        return float((await self._db.execute(stmt)).scalar_one())

    async def check(self, user_id: uuid.UUID) -> None:
        s = self._settings
        now = utcnow()
        if await self._count(user_id, _day_start(now)) >= s.ai_daily_user_request_limit:
            raise AiQuotaError
        if await self._count(user_id, now - timedelta(days=30)) >= s.ai_monthly_user_request_limit:
            raise AiQuotaError
        if await self.spent_today() >= s.ai_global_daily_budget_usd:
            logger.warning("ai_budget_exhausted")
            raise AiBudgetError
        if user_id in self._inflight:
            raise AiBusyError

    def estimate(self, input_tokens: int, output_tokens: int) -> float | None:
        s = self._settings
        if s.ai_price_input_per_mtok is None or s.ai_price_output_per_mtok is None:
            return None
        return round(
            (input_tokens * s.ai_price_input_per_mtok + output_tokens * s.ai_price_output_per_mtok)
            / 1_000_000,
            6,
        )

    async def record(
        self,
        user_id: uuid.UUID,
        *,
        feature: str,
        model: str,
        status: str,
        input_tokens: int = 0,
        output_tokens: int = 0,
        latency_ms: int = 0,
    ) -> None:
        self._db.add(
            AiUsageEvent(
                user_id=user_id,
                provider=self._settings.ai_provider,
                model=model[:80],
                feature=feature,
                input_tokens=input_tokens,
                output_tokens=output_tokens,
                estimated_cost=self.estimate(input_tokens, output_tokens),
                request_status=status,
                latency_ms=latency_ms,
            )
        )
        await self._db.commit()
        logger.info(
            "ai_request",
            feature=feature,
            status=status,
            input_tokens=input_tokens,
            output_tokens=output_tokens,
            latency_ms=latency_ms,
        )

    async def summary(self, user_id: uuid.UUID) -> dict[str, int]:
        now = utcnow()
        month = now - timedelta(days=30)
        tokens = (
            await self._db.execute(
                select(
                    func.coalesce(func.sum(AiUsageEvent.input_tokens), 0),
                    func.coalesce(func.sum(AiUsageEvent.output_tokens), 0),
                ).where(AiUsageEvent.user_id == user_id, AiUsageEvent.created_at >= month)
            )
        ).one()
        return {
            "requests_today": await self._count(user_id, _day_start(now)),
            "requests_this_month": await self._count(user_id, month),
            "daily_limit": self._settings.ai_daily_user_request_limit,
            "monthly_limit": self._settings.ai_monthly_user_request_limit,
            "input_tokens_this_month": int(tokens[0]),
            "output_tokens_this_month": int(tokens[1]),
        }
