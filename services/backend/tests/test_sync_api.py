"""Sync push/pull: idempotency, conflicts, tombstones, ownership, limits, multi-device."""

from __future__ import annotations

import uuid
from collections.abc import Iterator
from datetime import timedelta

import pytest
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rate_limit import LIMITS, Limit
from app.modules.goals.models import Goal, GoalMilestone
from app.modules.habits.models import HabitRecord
from app.modules.planner.models import Task
from app.modules.sync.service import SyncService
from tests.auth_harness import PASSWORD, AuthHarness, auth_harness
from tests.sync_helpers import (
    Device,
    goal_data,
    habit_data,
    milestone_data,
    new_id,
    op,
    record_data,
    record_id,
    task_data,
)

ADA = "ada@example.com"
BOB = "bob@example.com"


@pytest.fixture
def h() -> Iterator[AuthHarness]:
    with auth_harness() as harness:
        yield harness


def device(h: AuthHarness, email: str = ADA) -> Device:
    if not h.emails(email):
        h.register(email)
    response = h.login(email)
    assert response.status_code == 200, response.text
    return Device(h.client, response.json()["access_token"])


def count(h: AuthHarness, model) -> int:
    async def q(s: AsyncSession) -> int:
        return (await s.execute(select(func.count()).select_from(model))).scalar_one()

    return h.db(q)


# ---- authentication and envelope ------------------------------------------------------------


def test_sync_requires_authentication(h: AuthHarness) -> None:
    push = h.client.post("/api/v1/sync/push", json={"protocol": 1, "operations": []})
    pull = h.client.get("/api/v1/sync/pull")
    assert push.status_code == pull.status_code == 401
    assert pull.headers["www-authenticate"] == "Bearer"


@pytest.mark.parametrize(
    "body",
    [
        {"protocol": 2, "operations": [op("task", new_id(), task_data())]},
        {"protocol": 1, "operations": []},
        {"protocol": 1, "operations": [op("task", new_id(), task_data())] * 101},
        {"protocol": 1, "operations": [{**op("task", new_id(), task_data()), "user_id": "x"}]},
        {"protocol": 1, "operations": [op("task", "not-a-uuid", task_data())]},
    ],
)
def test_push_envelope_validation(h: AuthHarness, body: dict) -> None:
    d = device(h)
    response = h.client.post("/api/v1/sync/push", json=body, headers=d.headers)
    assert response.status_code == 422
    assert count(h, Task) == 0


def test_push_body_size_limit(h: AuthHarness) -> None:
    d = device(h)
    big = {"protocol": 1, "operations": [op("task", new_id(), task_data(notes="x" * 2_000_000))]}
    response = h.client.post("/api/v1/sync/push", json=big, headers=d.headers)
    assert response.status_code == 413 and response.json()["error"]["code"] == "payload_too_large"


@pytest.mark.parametrize(
    ("entity_type", "data", "reason"),
    [
        ("task", task_data(title="   "), "invalid_data"),
        ("task", task_data(end_minute=100), "invalid_data"),
        ("task", task_data(status="completed"), "invalid_data"),  # completed_at missing
        ("task", {**task_data(), "secret": 1}, "invalid_data"),
        ("calendar", task_data(), "unknown_entity"),
    ],
)
def test_invalid_operations_are_rejected_individually(
    h: AuthHarness, entity_type: str, data: dict, reason: str
) -> None:
    d = device(h)
    good = op("task", new_id(), task_data("Valid"))
    results = d.results(op(entity_type, new_id(), data), good)
    assert results[0]["status"] == "rejected" and results[0]["reason"] == reason
    assert results[1]["status"] == "applied"  # one bad operation does not block the batch
    assert count(h, Task) == 1


# ---- push / pull basics --------------------------------------------------------------------


def test_push_then_pull_roundtrip(h: AuthHarness) -> None:
    d = device(h)
    task_id = new_id()
    [result] = d.results(op("task", task_id, task_data()))
    assert result["status"] == "applied" and result["version"] == 1
    changes = d.sync_down()
    assert [(c["entity_type"], c["entity_id"], c["version"]) for c in changes] == [
        ("task", task_id, 1)
    ]
    assert changes[0]["data"]["title"] == "Write report"
    assert changes[0]["data"]["scheduled_date"] == "2026-11-21"
    assert "user_id" not in changes[0]["data"]
    assert d.sync_down() == []  # nothing new after the cursor


def test_push_is_idempotent(h: AuthHarness) -> None:
    d = device(h)
    operation = op("task", new_id(), task_data())
    first = d.results(operation)[0]
    again = d.results(operation)[0]
    assert first["status"] == "applied"
    assert again == {**first, "status": "already_applied"}
    assert count(h, Task) == 1
    # A replayed operation never re-applies an old snapshot over newer data.
    update = op("task", operation["entity_id"], task_data("Edited"), base=first["version"])
    d.results(update)
    assert d.results(operation)[0]["status"] == "already_applied"
    d.sync_down()
    assert d.known[operation["entity_id"]]["data"]["title"] == "Edited"


def test_versions_are_monotonic_across_entity_types(h: AuthHarness) -> None:
    d = device(h)
    results = d.results(
        op("task", new_id(), task_data()),
        op("goal", new_id(), goal_data()),
        op("habit", new_id(), habit_data()),
    )
    assert [r["version"] for r in results] == [1, 2, 3]


# ---- conflicts -----------------------------------------------------------------------------


def test_concurrent_update_is_a_conflict_and_keeps_server_data(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    task_id = new_id()
    v1 = a.results(op("task", task_id, task_data()))[0]["version"]
    b.sync_down()
    assert a.results(op("task", task_id, task_data("A edit"), base=v1))[0]["status"] == "applied"
    conflict = b.results(op("task", task_id, task_data("B edit"), base=v1))[0]
    assert conflict["status"] == "conflict" and conflict["reason"] == "version_mismatch"
    assert conflict["server"]["data"]["title"] == "A edit"
    assert conflict["server"]["deleted"] is False
    # B resolves "keep mine" with the server version as base: explicit overwrite.
    resolved = b.results(
        op("task", task_id, task_data("B edit"), base=conflict["server"]["version"])
    )
    assert resolved[0]["status"] == "applied"


def test_identical_concurrent_edits_auto_merge(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    task_id = new_id()
    v1 = a.results(op("task", task_id, task_data()))[0]["version"]
    done = task_data(status="completed", completed_at="2026-11-21T10:00:00+00:00")
    other_time = task_data(status="completed", completed_at="2026-11-21T11:30:00+00:00")
    va = a.results(op("task", task_id, done, base=v1))[0]["version"]
    merged = b.results(op("task", task_id, other_time, base=v1))[0]
    assert merged == {**merged, "status": "applied", "version": va}


def test_same_id_created_on_two_devices_conflicts_unless_identical(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    goal_id = new_id()
    a.results(op("goal", goal_id, goal_data()))
    assert b.results(op("goal", goal_id, goal_data()))[0]["status"] == "applied"
    exists = b.results(op("goal", goal_id, goal_data("Other")))[0]
    assert exists["status"] == "conflict" and exists["reason"] == "exists"


# ---- deletions and tombstones -----------------------------------------------------------------


def test_delete_propagates_and_stale_update_cannot_resurrect(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    task_id = new_id()
    v1 = a.results(op("task", task_id, task_data()))[0]["version"]
    b.sync_down()
    deleted = a.results(op("task", task_id, kind="delete", base=v1))[0]
    assert deleted["status"] == "applied" and deleted["version"] > v1
    # B was offline and edited the task meanwhile.
    stale = b.results(op("task", task_id, task_data("Offline edit"), base=v1))[0]
    assert stale["status"] == "conflict" and stale["reason"] == "deleted"
    assert stale["server"] == {"version": deleted["version"], "deleted": True, "data": None}
    changes = b.sync_down()
    assert changes[-1]["deleted"] is True and changes[-1]["data"] is None
    assert task_id not in b.known
    # Repeated deletion is idempotent.
    again = b.results(op("task", task_id, kind="delete", base=v1))[0]
    assert again["status"] == "applied" and again["version"] == deleted["version"]


def test_delete_of_an_edited_record_is_a_conflict(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    task_id = new_id()
    v1 = a.results(op("task", task_id, task_data()))[0]["version"]
    a.results(op("task", task_id, task_data("Edited"), base=v1))
    stale_delete = b.results(op("task", task_id, kind="delete", base=v1))[0]
    assert stale_delete["status"] == "conflict" and stale_delete["reason"] == "version_mismatch"
    assert stale_delete["server"]["data"]["title"] == "Edited"


def test_restore_requires_knowing_the_tombstone(h: AuthHarness) -> None:
    d = device(h)
    habit_id = new_id()
    d.results(op("habit", habit_id, habit_data()))
    rid = record_id(habit_id, "2026-11-20")
    v = d.results(op("habit_record", rid, record_data(habit_id, "2026-11-20")))[0]["version"]
    tomb = d.results(op("habit_record", rid, kind="delete", base=v))[0]["version"]
    blind = d.results(op("habit_record", rid, record_data(habit_id, "2026-11-20"), base=0))[0]
    assert blind["status"] == "conflict" and blind["reason"] == "deleted"
    restored = d.results(op("habit_record", rid, record_data(habit_id, "2026-11-20"), base=tomb))
    assert restored[0]["status"] == "applied"


def test_delete_of_unknown_entity_is_harmless(h: AuthHarness) -> None:
    d = device(h)
    result = d.results(op("task", new_id(), kind="delete", base=0))[0]
    assert result["status"] == "applied" and result["version"] == 0


def test_goal_delete_cascades_milestone_tombstones(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    goal_id, m1, m2 = new_id(), new_id(), new_id()
    results = a.results(
        op("goal", goal_id, goal_data()),
        op("milestone", m1, milestone_data(goal_id, "5 km", 0)),
        op("milestone", m2, milestone_data(goal_id, "10 km", 1)),
    )
    assert [r["status"] for r in results] == ["applied"] * 3
    b.sync_down()
    a.results(op("goal", goal_id, kind="delete", base=results[0]["version"]))
    deletions = [c for c in b.sync_down() if c["deleted"]]
    assert {c["entity_id"] for c in deletions} == {goal_id, m1, m2}
    late_child = a.results(op("milestone", new_id(), milestone_data(goal_id)))[0]
    assert late_child["status"] == "conflict" and late_child["reason"] == "parent_deleted"


def test_child_before_parent_is_retryable(h: AuthHarness) -> None:
    d = device(h)
    goal_id = new_id()
    early = d.results(op("milestone", new_id(), milestone_data(goal_id)))[0]
    assert early["status"] == "retry" and early["reason"] == "parent_missing"


def test_tombstone_purge_expires_old_cursors(h: AuthHarness) -> None:
    d = device(h)
    task_id = new_id()
    v = d.results(op("task", task_id, task_data()))[0]["version"]
    d.results(op("task", new_id(), task_data("Keep")))
    d.results(op("task", task_id, kind="delete", base=v))
    user_id = uuid.UUID(h.login(ADA).json()["user"]["id"])

    async def purge(s: AsyncSession) -> int:
        return await SyncService(s, user_id).purge_tombstones(older_than=timedelta(0))

    assert h.db(purge) == 1
    d.cursor = 1
    expired = d.pull()
    assert expired.status_code == 410 and expired.json()["error"]["code"] == "cursor_expired"
    d.cursor = 0  # full resync still works and returns only live data
    assert [c["data"]["title"] for c in d.sync_down()] == ["Keep"]


# ---- habit records --------------------------------------------------------------------------


def test_habit_record_identity_is_habit_and_day(h: AuthHarness) -> None:
    a, b = device(h), device(h)
    habit_id = new_id()
    a.results(op("habit", habit_id, habit_data()))
    wrong = a.results(op("habit_record", new_id(), record_data(habit_id, "2026-11-21")))[0]
    assert wrong["status"] == "rejected" and wrong["reason"] == "invalid_id"
    rid = record_id(habit_id, "2026-11-21")
    assert (
        a.results(op("habit_record", rid, record_data(habit_id, "2026-11-21")))[0]["status"]
        == "applied"
    )
    # Both devices marked the same day done offline: deduplicated, not a conflict.
    same = b.results(op("habit_record", rid, record_data(habit_id, "2026-11-21")))[0]
    assert same["status"] == "applied"
    differs = b.results(op("habit_record", rid, record_data(habit_id, "2026-11-21", "missed")))[0]
    assert differs["status"] == "conflict"
    assert count(h, HabitRecord) == 1


# ---- ownership ------------------------------------------------------------------------------


def test_cross_account_data_is_invisible_and_unchangeable(h: AuthHarness) -> None:
    ada, bob = device(h, ADA), device(h, BOB)
    goal_id = new_id()
    v = ada.results(op("goal", goal_id, goal_data("Ada's goal")))[0]["version"]
    assert bob.sync_down() == []
    # Bob guesses Ada's id: he can only ever address his own rows.
    assert bob.results(op("goal", goal_id, kind="delete", base=v))[0]["version"] == 0
    hijack = bob.results(op("milestone", new_id(), milestone_data(goal_id)))[0]
    assert hijack["status"] == "retry" and hijack["reason"] == "parent_missing"
    own = bob.results(op("goal", goal_id, goal_data("Bob's goal")))[0]
    assert own["status"] == "applied"
    ada.sync_down()
    assert ada.known[goal_id]["data"]["title"] == "Ada's goal"
    assert count(h, Goal) == 2  # separate rows, same client id, different owners
    assert {c["data"]["title"] for c in bob.sync_down()} == {"Bob's goal"}


# ---- pagination ------------------------------------------------------------------------------


def test_pull_pagination_is_complete_and_ordered(h: AuthHarness) -> None:
    d = device(h)
    for batch in range(3):
        d.results(*[op("task", new_id(), task_data(f"T{batch}-{i}")) for i in range(9)])
    habit_id = new_id()
    d.results(op("habit", habit_id, habit_data()))
    pages = []
    while True:
        body = d.pull(limit=10).json()
        pages.append(body)
        d.cursor = body["next_cursor"]
        if not body["has_more"]:
            break
    versions = [c["version"] for p in pages for c in p["changes"]]
    assert versions == list(range(1, 29))
    assert [len(p["changes"]) for p in pages] == [10, 10, 8]
    assert d.pull().json() == {**d.pull().json(), "changes": [], "has_more": False}
    bad = h.client.get("/api/v1/sync/pull", params={"limit": 501}, headers=d.headers)
    assert bad.status_code == 422


# ---- rate limits -----------------------------------------------------------------------------


def test_sync_rate_limits(h: AuthHarness, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setitem(LIMITS, "sync_pull_user", Limit("sync_pull_user", 3, 900))
    d = device(h)
    statuses = [d.pull().status_code for _ in range(4)]
    assert statuses == [200, 200, 200, 429]


# ---- export and account deletion ---------------------------------------------------------------


def test_export_includes_live_synced_data_only(h: AuthHarness) -> None:
    d = device(h)
    goal_id, gone = new_id(), new_id()
    d.results(op("goal", goal_id, goal_data()), op("milestone", new_id(), milestone_data(goal_id)))
    v = d.results(op("task", gone, task_data("Deleted")))[0]["version"]
    d.results(op("task", gone, kind="delete", base=v))
    bob = device(h, BOB)
    bob.results(op("task", new_id(), task_data("Bob only")))
    export = h.client.get("/api/v1/users/me/export", headers=d.headers).json()
    assert export["format"] == "lifepilot.account-export.v2"
    life = export["life_data"]
    assert [g["id"] for g in life["goal"]] == [goal_id]
    assert len(life["milestone"]) == 1
    assert life["task"] == []  # deleted task not exported
    assert "Bob only" not in str(export)


def test_account_deletion_removes_life_data_and_blocks_stale_clients(h: AuthHarness) -> None:
    stale = device(h)
    stale.results(op("task", new_id(), task_data()), op("goal", new_id(), goal_data()))
    bob = device(h, BOB)
    bob.results(op("task", new_id(), task_data("Bob")))
    response = h.client.request(
        "DELETE", "/api/v1/users/me", headers=stale.headers, json={"password": PASSWORD}
    )
    assert response.status_code == 204
    assert count(h, Task) == 1 and count(h, Goal) == 0 and count(h, GoalMilestone) == 0
    # Scenario E: the stale device comes back and tries to restore its data.
    retry = stale.push(op("task", new_id(), task_data("Restore me")))
    assert retry.status_code == 401
    assert stale.pull().status_code == 401
    assert count(h, Task) == 1  # only Bob's task remains
