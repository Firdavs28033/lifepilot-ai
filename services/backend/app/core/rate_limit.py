"""Rate limiting for abuse-prone endpoints.

Fixed-window counters keyed by scope + subject (client IP or normalised email hash).
Windows expire on their own, so limits are temporary; there is no permanent lockout that an
attacker could use to deny service to a victim.
"""

from __future__ import annotations

import hashlib
import ipaddress
import time
from dataclasses import dataclass
from typing import Protocol

from fastapi import Request
from redis.asyncio import Redis

from app.core.errors import AppError


@dataclass(frozen=True)
class Limit:
    scope: str
    max_requests: int
    window_seconds: int


# Defaults (documented in docs/AUTHENTICATION.md and SECURITY.md).
LIMITS = {
    "register_ip": Limit("register_ip", 5, 3600),
    "login_ip": Limit("login_ip", 30, 900),
    "login_account": Limit("login_account", 10, 900),
    "refresh_ip": Limit("refresh_ip", 60, 900),
    "verify_account": Limit("verify_account", 10, 900),
    "resend_account": Limit("resend_account", 3, 3600),
    "resend_ip": Limit("resend_ip", 10, 3600),
    "forgot_account": Limit("forgot_account", 3, 3600),
    "forgot_ip": Limit("forgot_ip", 10, 3600),
    "reset_account": Limit("reset_account", 10, 900),
    "oauth_ip": Limit("oauth_ip", 30, 900),
    "sync_push_user": Limit("sync_push_user", 120, 900),
    "sync_pull_user": Limit("sync_pull_user", 600, 900),
    # Requests that may reach an AI provider (quotas and budget are enforced separately).
    "ai_user": Limit("ai_user", 30, 900),
}


class RateLimitedError(AppError):
    status_code = 429
    code = "rate_limited"
    message = "Too many attempts. Please wait and try again."

    def __init__(self, retry_after: int) -> None:
        super().__init__()
        self.retry_after = max(1, retry_after)


class RateLimiter(Protocol):
    async def hit(self, key: str, window_seconds: int) -> tuple[int, int]:
        """Count one request; returns (count in window, seconds until reset)."""
        ...


class InMemoryRateLimiter:
    """Single-process limiter for tests and local runs without Redis."""

    def __init__(self) -> None:
        self._windows: dict[str, tuple[int, float]] = {}

    async def hit(self, key: str, window_seconds: int) -> tuple[int, int]:
        now = time.monotonic()
        count, reset_at = self._windows.get(key, (0, now + window_seconds))
        if now >= reset_at:
            count, reset_at = 0, now + window_seconds
        count += 1
        self._windows[key] = (count, reset_at)
        return count, int(reset_at - now) + 1


class RedisRateLimiter:
    def __init__(self, redis: Redis) -> None:
        self._redis = redis

    async def hit(self, key: str, window_seconds: int) -> tuple[int, int]:
        full_key = f"rl:{key}"
        pipe = self._redis.pipeline(transaction=True)
        pipe.incr(full_key)
        pipe.expire(full_key, window_seconds, nx=True)
        pipe.ttl(full_key)
        count, _, ttl = await pipe.execute()
        return int(count), int(ttl) if int(ttl) > 0 else window_seconds


def subject_hash(value: str) -> str:
    """Keys never contain raw emails or IPs."""
    return hashlib.sha256(value.encode()).hexdigest()[:32]


async def enforce(limiter: RateLimiter, limit: Limit, subject: str) -> None:
    count, reset_in = await limiter.hit(
        f"{limit.scope}:{subject_hash(subject)}", limit.window_seconds
    )
    if count > limit.max_requests:
        raise RateLimitedError(retry_after=reset_in)


def client_ip(request: Request, trusted_proxies: list[str]) -> str:
    """Peer address, or the right-most untrusted X-Forwarded-For hop behind a trusted proxy."""
    peer = request.client.host if request.client else "unknown"
    if peer not in trusted_proxies:
        return peer
    forwarded = request.headers.get("x-forwarded-for", "")
    hops = [h.strip() for h in forwarded.split(",") if h.strip()]
    for hop in reversed(hops):
        if hop in trusted_proxies:
            continue
        try:
            ipaddress.ip_address(hop)
        except ValueError:
            return peer
        return hop
    return peer
