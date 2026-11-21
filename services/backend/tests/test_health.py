from __future__ import annotations

import asyncio
import time

from app.core.config import Settings
from tests.conftest import build_client, failing_check, ok_check


def test_live_returns_ok(client) -> None:
    response = client.get("/health/live")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_live_does_not_depend_on_dependencies(settings: Settings) -> None:
    calls: list[str] = []

    async def tracking_failure() -> None:
        calls.append("called")
        raise ConnectionError("down")

    _, client = build_client(settings, {"database": tracking_failure, "redis": tracking_failure})
    with client:
        response = client.get("/health/live")
    assert response.status_code == 200
    assert calls == []


def test_ready_when_all_checks_pass(client) -> None:
    response = client.get("/health/ready")
    assert response.status_code == 200
    assert response.json() == {"status": "ready", "checks": {"database": "ok", "redis": "ok"}}


def test_not_ready_when_a_dependency_fails(settings: Settings) -> None:
    _, client = build_client(settings, {"database": failing_check, "redis": ok_check})
    with client:
        response = client.get("/health/ready")
    assert response.status_code == 503
    assert response.json() == {
        "status": "not_ready",
        "checks": {"database": "unavailable", "redis": "ok"},
    }


def test_ready_does_not_leak_error_details(settings: Settings) -> None:
    _, client = build_client(settings, {"database": failing_check, "redis": failing_check})
    with client:
        response = client.get("/health/ready")
    body = response.text
    for secret_fragment in ("SUPER_SECRET", "db.internal", "postgresql://", "5432"):
        assert secret_fragment not in body


def test_ready_check_is_bounded_by_timeout(settings: Settings) -> None:
    async def hanging_check() -> None:
        await asyncio.sleep(30)

    _, client = build_client(settings, {"database": hanging_check, "redis": ok_check})
    with client:
        start = time.perf_counter()
        response = client.get("/health/ready")
        elapsed = time.perf_counter() - start

    assert response.status_code == 503
    assert response.json()["checks"]["database"] == "unavailable"
    # Timeout is 0.5s in test settings; allow generous scheduling slack.
    assert elapsed < 3


def test_ready_checks_run_concurrently(settings: Settings) -> None:
    async def slow_ok() -> None:
        await asyncio.sleep(0.3)

    _, client = build_client(settings, {"database": slow_ok, "redis": slow_ok})
    with client:
        start = time.perf_counter()
        response = client.get("/health/ready")
        elapsed = time.perf_counter() - start
    assert response.status_code == 200
    assert elapsed < 0.55


def test_health_responses_include_request_id(client) -> None:
    response = client.get("/health/live")
    assert len(response.headers["X-Request-ID"]) >= 8
