"""Redis client factory and connectivity check."""

from __future__ import annotations

from redis.asyncio import Redis


def create_redis(redis_url: str, *, timeout: float = 2.0) -> Redis:
    return Redis.from_url(
        redis_url,
        socket_connect_timeout=timeout,
        socket_timeout=timeout,
        decode_responses=True,
        health_check_interval=30,
    )


async def ping_redis(client: Redis) -> None:
    """Raise if Redis is unreachable. Caller applies the timeout."""
    if not await client.ping():
        raise ConnectionError("redis ping failed")
