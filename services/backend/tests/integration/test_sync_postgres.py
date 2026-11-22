"""Sync on real PostgreSQL: concurrency, cursor correctness, constraints, multi-device.

Same opt-in as test_postgres_redis.py (LIFEPILOT_INTEGRATION_DATABASE_URL / _REDIS_URL,
database name ending in ``_integration``, migrated with ``alembic upgrade head``).
"""

from __future__ import annotations

import asyncio
import uuid
from collections.abc import AsyncIterator, Iterator

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, select, text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncEngine, async_sessionmaker

from app.infrastructure.database import create_engine, create_session_factory
from app.infrastructure.email import CaptureEmailService
from app.main import create_app
from app.modules.goals.models import Goal, GoalMilestone
from app.modules.identity.models import User
from app.modules.planner.models import Task
from app.modules.sync.schemas import PushOperation
from app.modules.sync.service import SyncService
from tests.auth_harness import PASSWORD
from tests.conftest import ok_check
from tests.integration.test_postgres_redis import (
    DB_URL,
    REDIS_URL,
    _reset_rate_limits,
    _settings,
    _truncate,
)
from tests.sync_helpers import Device, goal_data, milestone_data, new_id, op, task_data

pytestmark = [
    pytest.mark.integration,
    pytest.mark.skipif(not (DB_URL and REDIS_URL), reason="integration URLs not set"),
]

SYNC_TABLES = (
    "habit_records, goal_milestones, habits, goals, tasks, sync_operations, sync_user_state"
)


async def _clean(engine: AsyncEngine) -> None:
    async with engine.begin() as conn:
        await conn.execute(text(f"TRUNCATE {SYNC_TABLES} CASCADE"))
    await _truncate(engine)


@pytest.fixture
async def factory() -> AsyncIterator[async_sessionmaker]:
    engine = create_engine(_settings().database_url.get_secret_value())
    await _clean(engine)
    yield create_session_factory(engine)
    await engine.dispose()


async def _user(factory: async_sessionmaker, email: str = "sync@example.com") -> uuid.UUID:
    async with factory() as s:
        user = User(email=email, normalized_email=email)
        s.add(user)
        await s.commit()
        return user.id


def _ops(*raw: dict) -> list[PushOperation]:
    return [PushOperation.model_validate(r) for r in raw]


async def _push(factory: async_sessionmaker, user_id: uuid.UUID, *raw: dict):
    async with factory() as s:
        return (await SyncService(s, user_id).push(_ops(*raw))).results


async def test_concurrent_pushes_allocate_unique_contiguous_revisions(factory) -> None:
    user_id = await _user(factory)
    batches = [[op("task", new_id(), task_data(f"{b}-{i}")) for i in range(5)] for b in range(8)]
    results = await asyncio.gather(*(_push(factory, user_id, *b) for b in batches))
    versions = sorted(r.version for batch in results for r in batch)
    assert versions == list(range(1, 41))
    assert all(r.status == "applied" for batch in results for r in batch)


async def test_concurrent_conflicting_updates_one_wins_one_conflicts(factory) -> None:
    user_id = await _user(factory)
    task_id = new_id()
    [created] = await _push(factory, user_id, op("task", task_id, task_data()))
    a = op("task", task_id, task_data("Device A"), base=created.version)
    b = op("task", task_id, task_data("Device B"), base=created.version)
    (ra,), (rb,) = await asyncio.gather(_push(factory, user_id, a), _push(factory, user_id, b))
    assert sorted([ra.status, rb.status]) == ["applied", "conflict"]
    loser = ra if ra.status == "conflict" else rb
    assert loser.server is not None and loser.server.data is not None
    assert loser.server.data["title"] in {"Device A", "Device B"}


async def test_concurrent_duplicate_operation_applies_once(factory) -> None:
    user_id = await _user(factory)
    same = op("task", new_id(), task_data())
    (r1,), (r2,) = await asyncio.gather(
        _push(factory, user_id, same), _push(factory, user_id, same)
    )
    assert sorted([r1.status, r2.status]) == ["already_applied", "applied"]
    assert r1.version == r2.version
    async with factory() as s:
        assert (await s.execute(select(func.count()).select_from(Task))).scalar_one() == 1


async def test_pull_never_skips_changes_under_concurrent_writes(factory) -> None:
    user_id = await _user(factory)
    created: set[str] = set()
    seen: dict[str, int] = {}
    cursor = 0
    stop = asyncio.Event()

    async def writer(n: int) -> None:
        for i in range(10):
            entity = new_id()
            await _push(factory, user_id, op("task", entity, task_data(f"w{n}-{i}")))
            created.add(entity)

    async def reader() -> None:
        nonlocal cursor
        while True:
            # Read the flag before pulling: a pull that started before the last writer
            # finished must not end the loop.
            writers_done = stop.is_set()
            async with factory() as s:
                page = await SyncService(s, user_id).pull(cursor, 7)
            for change in page.changes:
                assert change.version > cursor  # strictly increasing, no going back
                seen[str(change.entity_id)] = change.version
                cursor = change.version
            if writers_done and not page.has_more:
                return
            await asyncio.sleep(0)

    read = asyncio.create_task(reader())
    await asyncio.gather(*(writer(n) for n in range(5)))
    stop.set()
    await read
    assert set(seen) == created  # every committed change was observed
    assert len(created) == 50


async def test_database_blocks_cross_account_parent_reference(factory) -> None:
    ada, bob = await _user(factory, "ada@example.com"), await _user(factory, "bob@example.com")
    goal_id = uuid.uuid4()
    async with factory() as s:
        s.add(Goal(user_id=ada, id=goal_id, server_version=1, **_goal_columns()))
        await s.commit()
    async with factory() as s:
        s.add(
            GoalMilestone(
                user_id=bob,
                id=uuid.uuid4(),
                goal_id=goal_id,
                server_version=1,
                title="hijack",
                is_done=False,
                sort_order=0,
            )
        )
        with pytest.raises(IntegrityError):
            await s.commit()


def _goal_columns() -> dict:
    return {"title": "G", "category": "health", "status": "active"}


async def test_unique_habit_record_per_day_constraint(factory) -> None:
    user_id = await _user(factory)
    habit_id = new_id()
    await _push(factory, user_id, op("habit", habit_id, _habit()))
    async with factory() as s:
        await s.execute(
            text(
                "INSERT INTO habit_records (user_id, id, habit_id, record_date, status, "
                "server_version, created_at, updated_at) VALUES (:u, :i, :h, '2026-11-21', "
                "'done', 99, now(), now())"
            ),
            {"u": user_id, "i": uuid.uuid4(), "h": uuid.UUID(habit_id)},
        )
        await s.commit()
        with pytest.raises(IntegrityError):
            await s.execute(
                text(
                    "INSERT INTO habit_records (user_id, id, habit_id, record_date, status, "
                    "server_version, created_at, updated_at) VALUES (:u, :i, :h, "
                    "'2026-11-21', 'missed', 100, now(), now())"
                ),
                {"u": user_id, "i": uuid.uuid4(), "h": uuid.UUID(habit_id)},
            )


def _habit() -> dict:
    return {
        "title": "Read",
        "schedule_mask": 127,
        "start_date": "2026-11-01",
        "status": "active",
    }


# ---- multi-device scenarios through the HTTP API ---------------------------------------------


@pytest.fixture
def api() -> Iterator[TestClient]:
    app = create_app(_settings())
    app.state.readiness_checks = {"database": ok_check, "redis": ok_check}
    app.state.email_service = CaptureEmailService()
    app.state.identity_providers = {}
    with TestClient(app, raise_server_exceptions=False) as client:
        client.portal.call(_clean, app.state.db_engine)  # type: ignore[union-attr]
        client.portal.call(_reset_rate_limits, app.state.redis)  # type: ignore[union-attr]
        yield client


def _device(client: TestClient, email: str) -> Device:
    client.post("/api/v1/auth/register", json={"email": email, "password": PASSWORD})
    login = client.post("/api/v1/auth/login", json={"email": email, "password": PASSWORD})
    assert login.status_code == 200, login.text
    return Device(client, login.json()["access_token"])


def test_scenarios_a_b_c_two_devices_one_account(api: TestClient) -> None:
    a, b = _device(api, "multi@example.com"), _device(api, "multi@example.com")
    # A: offline-created task is pushed later and appears on B.
    task_id = new_id()
    v1 = a.results(op("task", task_id, task_data("Created offline")))[0]["version"]
    b.sync_down()
    assert b.known[task_id]["data"]["title"] == "Created offline"
    # B: independent edits of the same record → conflict, nothing silently lost.
    assert a.results(op("task", task_id, task_data("A"), base=v1))[0]["status"] == "applied"
    conflict = b.results(op("task", task_id, task_data("B"), base=v1))[0]
    assert conflict["status"] == "conflict" and conflict["server"]["data"]["title"] == "A"
    # C: A deletes; B (offline) cannot resurrect, and learns about the deletion.
    a.sync_down()
    a.results(op("task", task_id, kind="delete", base=a.version(task_id)))
    stale = b.results(op("task", task_id, task_data("B again"), base=v1))[0]
    assert stale["status"] == "conflict" and stale["reason"] == "deleted"
    b.sync_down()
    assert task_id not in b.known


def test_scenario_d_two_accounts_same_device_are_isolated(api: TestClient) -> None:
    ada, bob = _device(api, "ada@example.com"), _device(api, "bob@example.com")
    goal_id = new_id()
    ada.results(op("goal", goal_id, goal_data("Ada")))
    bob.results(op("milestone", new_id(), milestone_data(goal_id)))
    assert bob.sync_down() == []
    assert {c["data"]["title"] for c in ada.sync_down()} == {"Ada"}


def test_scenario_e_deleted_account_cannot_be_restored(api: TestClient) -> None:
    stale = _device(api, "gone@example.com")
    stale.results(op("task", new_id(), task_data()))
    deleted = api.request(
        "DELETE", "/api/v1/users/me", headers=stale.headers, json={"password": PASSWORD}
    )
    assert deleted.status_code == 204
    assert stale.push(op("task", new_id(), task_data("Restore"))).status_code == 401
    # Re-registering the same email is a new, empty account.
    fresh = _device(api, "gone@example.com")
    assert fresh.sync_down() == []


async def test_concurrent_ai_action_confirmation_executes_once(factory) -> None:
    from datetime import date as _date

    from app.modules.intelligence.actions import ActionService

    user_id = await _user(factory)
    today = _date(2026, 11, 21)
    async with factory() as s:
        proposal = await ActionService(s, user_id, today).propose(
            "create_task",
            "Study",
            {"title": "Study", "scheduled_date": "2026-11-22", "start_minute": 600},
        )
        await s.commit()
        pid = proposal.id

    async def confirm(key: str) -> str:
        async with factory() as s:
            return (await ActionService(s, user_id, today).confirm(pid, 1, key)).status

    results = await asyncio.gather(confirm("key-aaaa1"), confirm("key-bbbb2"), confirm("key-cccc3"))
    assert set(results) == {"executed"}
    async with factory() as s:
        assert (await s.execute(select(func.count()).select_from(Task))).scalar_one() == 1
