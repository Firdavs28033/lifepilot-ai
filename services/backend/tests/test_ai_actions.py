"""AI action engine (Prompt 006.1, docs/AI_ACTION_PROTOCOL.md): lifecycle, editing, schedule
validation, revision-bound confirmation, idempotency, batches, undo, isolation and outcomes.
Fake provider only; synthetic data only."""

from __future__ import annotations

import uuid
from collections.abc import Iterator
from datetime import timedelta
from typing import Any

import pytest
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession

from app.infrastructure.database import utcnow
from app.modules.intelligence.models import AiActionProposal, AiMemory
from tests.auth_harness import AuthHarness, auth_harness
from tests.sync_helpers import Device, new_id, op, task_data
from tests.test_ai_api import (
    ADA,
    BOB,
    TODAY,
    action,
    confirm,
    consent,
    count,
    device,
    propose,
)


@pytest.fixture
def h() -> Iterator[AuthHarness]:
    with auth_harness(ai_enabled=True, ai_provider="fake") as harness:
        yield harness


DAY = (TODAY + timedelta(days=2)).isoformat()
API = "/api/v1/ai/actions"


def english(**overrides: Any) -> dict[str, Any]:
    return action(
        "create_task",
        {
            "title": "English practice",
            "scheduled_date": DAY,
            "start_minute": 1080,
            "end_minute": 1105,
            "priority": "medium",
            "category": "learning",
            **overrides,
        },
        summary="Practise English for 25 minutes",
    )


def edit(h: AuthHarness, d: Device, p: dict, **payload: Any) -> Any:
    return h.client.patch(f"{API}/{p['id']}", headers=d.headers, json={"payload": payload})


def validate(h: AuthHarness, d: Device, p: dict) -> Any:
    return h.client.post(f"{API}/{p['id']}/validate", headers=d.headers)


def tasks(d: Device) -> list[dict]:
    d.sync_down()
    return [c["data"] for c in d.known.values() if c["entity_type"] == "task"]


def existing_task(d: Device, title: str, start: int, end: int, day: str = DAY) -> str:
    tid = new_id()
    d.results(
        op("task", tid, task_data(title, scheduled_date=day, start_minute=start, end_minute=end))
    )
    return tid


# ---- scenario A: edit before confirming -----------------------------------------------------


def test_edited_recommendation_needs_validation_of_the_new_revision(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    [p] = propose(h, d, english())
    assert (p["status"], p["revision"], p["validated_revision"]) == ("validated", 1, 1)

    later = (TODAY + timedelta(days=3)).isoformat()
    e = edit(h, d, p, scheduled_date=later, start_minute=420, end_minute=465, priority="high")
    assert e.status_code == 200
    p2 = e.json()
    assert (p2["status"], p2["revision"], p2["edited"]) == ("proposed", 2, True)
    assert p2["original_payload"]["start_minute"] == 1080  # what the AI first suggested

    # The old revision can no longer be confirmed, and the new one is not validated yet.
    assert confirm(h, d, p).json()["error"]["code"] == "proposal_not_validated"
    v = validate(h, d, p2).json()
    assert (v["status"], v["validated_revision"]) == ("validated", 2)
    stale_view = confirm(h, d, p)  # revision 1 from the first card
    assert stale_view.json()["error"]["code"] == "proposal_revision_mismatch"

    done = confirm(h, d, v).json()
    assert done["status"] == "executed"
    [t] = tasks(d)
    assert (t["scheduled_date"], t["start_minute"], t["end_minute"], t["priority"]) == (
        later,
        420,
        465,
        "high",
    )


def test_edits_cannot_change_the_target_or_add_fields(h: AuthHarness) -> None:
    d = device(h)
    tid = existing_task(d, "Report", 900, 960)
    consent(h, d)
    [p] = propose(
        h,
        d,
        action(
            "reschedule_task",
            {"task_id": tid, "scheduled_date": DAY, "start_minute": 540, "end_minute": 600},
        ),
    )
    r = edit(h, d, p, task_id=new_id())
    assert r.status_code == 422 and r.json()["error"]["code"] == "proposal_target_changed"
    r = edit(h, d, p, user_id=str(uuid.uuid4()))
    assert r.status_code == 422 and r.json()["error"]["code"] == "proposal_invalid"
    r = edit(h, d, p, end_minute=500)  # ends before it starts
    assert r.status_code == 422


# ---- scenario B: reschedule shows old and new, updates the same task -------------------------


def test_reschedule_updates_the_original_task_without_duplicating(h: AuthHarness) -> None:
    d = device(h)
    tid = existing_task(d, "Important report", 900, 960)
    consent(h, d)
    [p] = propose(
        h,
        d,
        action(
            "reschedule_task",
            {"task_id": tid, "scheduled_date": DAY, "start_minute": 540, "end_minute": 600},
        ),
    )
    current = p["validation"]["current"]
    assert (current["title"], current["start_minute"], current["end_minute"]) == (
        "Important report",
        900,
        960,
    )
    assert confirm(h, d, p).json()["status"] == "executed"
    [t] = tasks(d)
    assert (t["title"], t["start_minute"], t["end_minute"]) == ("Important report", 540, 600)
    assert d.known[tid]["data"]["start_minute"] == 540  # same id, updated in place


def test_update_priority_changes_only_the_priority(h: AuthHarness) -> None:
    d = device(h)
    tid = existing_task(d, "Taxes", 600, 660)
    consent(h, d)
    [p] = propose(h, d, action("update_priority", {"task_id": tid, "priority": "high"}))
    assert confirm(h, d, p).json()["status"] == "executed"
    [t] = tasks(d)
    assert (t["title"], t["start_minute"], t["priority"]) == ("Taxes", 600, "high")


# ---- schedule validation ------------------------------------------------------------------


def test_overlap_is_a_conflict_with_alternatives_and_nothing_else_moves(h: AuthHarness) -> None:
    d = device(h)
    existing_task(d, "Gym", 1080, 1140)
    consent(h, d)
    [p] = propose(h, d, english())
    assert p["status"] == "conflict"
    [issue] = p["validation"]["issues"]
    assert issue["code"] == "overlap" and issue["with"][0]["title"] == "Gym"
    alts = p["validation"]["alternatives"]
    assert alts and all(a["end_minute"] - a["start_minute"] == 25 for a in alts)
    assert all(not (a["start_minute"] < 1140 and 1080 < a["end_minute"]) for a in alts)
    assert confirm(h, d, p).json()["error"]["code"] == "proposal_not_validated"

    p2 = edit(h, d, p, **alts[0]).json()
    v = validate(h, d, p2).json()
    assert v["status"] == "validated"
    assert confirm(h, d, v).json()["status"] == "executed"
    gym = next(t for t in tasks(d) if t["title"] == "Gym")
    assert (gym["start_minute"], gym["end_minute"]) == (1080, 1140)  # never moved


def test_duplicate_task_is_a_conflict(h: AuthHarness) -> None:
    d = device(h)
    existing_task(d, "English practice", 600, 630)
    consent(h, d)
    [p] = propose(h, d, english())
    assert p["status"] == "conflict"
    assert [i["code"] for i in p["validation"]["issues"]] == ["duplicate"]


def test_a_conflict_created_after_validation_stops_execution(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    [p] = propose(h, d, english())
    assert p["status"] == "validated"
    existing_task(d, "Dinner", 1070, 1110)  # booked on another device meanwhile
    r = confirm(h, d, p).json()
    assert r["status"] == "conflict" and r["validation"]["issues"][0]["code"] == "overlap"
    assert [t["title"] for t in tasks(d)] == ["Dinner"]


# ---- confirmation security ---------------------------------------------------------------


def test_duplicate_confirmation_executes_once_and_keys_cannot_be_reused(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    p1, p2 = propose(h, d, english(), english(title="Read", start_minute=600, end_minute=630))
    first = confirm(h, d, p1, key="same-key-123").json()
    replay = confirm(h, d, p1, key="same-key-123").json()
    assert first["result"] == replay["result"] and replay["status"] == "executed"
    assert len(tasks(d)) == 1
    reused = confirm(h, d, p2, key="same-key-123")
    assert reused.status_code == 409 and reused.json()["error"]["code"] == "idempotency_key_reused"


def test_confirmation_needs_consent_but_rejecting_does_not(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    [p] = propose(h, d, english())
    h.client.patch("/api/v1/ai/preferences", headers=d.headers, json={"ai_enabled": False})
    assert confirm(h, d, p).status_code == 403
    assert validate(h, d, p).status_code == 403
    r = h.client.post(f"{API}/{p['id']}/reject", headers=d.headers)
    assert r.json()["status"] == "rejected"
    assert tasks(d) == []


def test_other_accounts_cannot_see_edit_validate_confirm_or_undo(h: AuthHarness) -> None:
    ada, bob = device(h, ADA), device(h, BOB)
    consent(h, ada)
    consent(h, bob)
    [p] = propose(h, ada, english())
    pid = p["id"]
    assert h.client.get(f"{API}/{pid}", headers=bob.headers).status_code == 404
    assert edit(h, bob, p, priority="high").status_code == 404
    assert validate(h, bob, p).status_code == 404
    assert confirm(h, bob, p).status_code == 404
    assert h.client.post(f"{API}/{pid}/undo", headers=bob.headers).status_code == 404
    batch = h.client.post(
        f"{API}/batch/confirm",
        headers=bob.headers,
        json={"items": [{"id": pid, "revision": 1}], "idempotency_key": "bob-batch-1"},
    ).json()
    assert batch["results"][0]["ok"] is False and tasks(ada) == []


def test_unavailable_and_unknown_actions_are_never_proposed(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    props = propose(
        h,
        d,
        action("create_focus_session", {"minutes": 25}),
        action("delete_all_tasks", {}),
        english(user_id=str(uuid.uuid4())),  # injected extra field
    )
    assert props == []
    types = {
        t["action_type"]: t["available"]
        for t in h.client.get(f"{API}/types", headers=d.headers).json()
    }
    assert types["create_focus_session"] is False and types["update_priority"] is True


def test_previewing_and_expiry(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    p1, p2 = propose(h, d, english(), english(title="Read", start_minute=600, end_minute=630))
    seen = h.client.get(f"{API}/{p1['id']}", headers=d.headers).json()
    assert seen["status"] == "previewed"
    assert confirm(h, d, seen).json()["status"] == "executed"

    async def expire(s: AsyncSession) -> None:
        await s.execute(
            update(AiActionProposal)
            .where(AiActionProposal.id == uuid.UUID(p2["id"]))
            .values(expires_at=utcnow() - timedelta(seconds=1))
        )

    h.db(expire)
    r = edit(h, d, p2, priority="high")
    assert r.status_code == 409 and r.json()["error"]["code"] == "proposal_expired"
    assert h.client.get(f"{API}/{p2['id']}", headers=d.headers).json()["status"] == "expired"


# ---- batch --------------------------------------------------------------------------------


def test_batch_reports_each_operation_and_never_hides_failures(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    good, clash, edited = propose(
        h,
        d,
        english(),
        english(title="Read", start_minute=600, end_minute=630),
        english(title="Walk", start_minute=700, end_minute=730),
    )
    existing_task(d, "Call", 610, 640)  # makes "Read" overlap after validation
    edit(h, d, edited, priority="high")  # revision 2, not validated
    r = h.client.post(
        f"{API}/batch/confirm",
        headers=d.headers,
        json={
            "items": [
                {"id": good["id"], "revision": 1},
                {"id": clash["id"], "revision": 1},
                {"id": edited["id"], "revision": 1},
            ],
            "idempotency_key": "batch-key-1",
        },
    ).json()["results"]
    assert [(x["ok"], x["status"] or x["error"]) for x in r] == [
        (True, "executed"),
        (False, "conflict"),
        (False, "proposal_not_validated"),
    ]
    assert sorted(t["title"] for t in tasks(d)) == ["Call", "English practice"]


# ---- undo --------------------------------------------------------------------------------


def test_undo_create_removes_it_through_sync(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    [p] = propose(h, d, english())
    done = confirm(h, d, p).json()
    assert len(tasks(d)) == 1
    undone = h.client.post(f"{API}/{p['id']}/undo", headers=d.headers).json()
    assert undone["undone_at"] and undone["can_undo"] is False
    changes = d.sync_down()
    assert [c["deleted"] for c in changes] == [True]
    assert done["status"] == undone["status"] == "executed"  # history is kept
    again = h.client.post(f"{API}/{p['id']}/undo", headers=d.headers).json()
    assert again["undone_at"] == undone["undone_at"]  # idempotent


def test_undo_reschedule_restores_the_old_time(h: AuthHarness) -> None:
    d = device(h)
    tid = existing_task(d, "Report", 900, 960)
    consent(h, d)
    [p] = propose(
        h,
        d,
        action(
            "reschedule_task",
            {"task_id": tid, "scheduled_date": DAY, "start_minute": 540, "end_minute": 600},
        ),
    )
    confirm(h, d, p)
    h.client.post(f"{API}/{p['id']}/undo", headers=d.headers)
    [t] = tasks(d)
    assert (t["start_minute"], t["end_minute"]) == (900, 960)


def test_undo_never_overwrites_newer_user_changes(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    [p] = propose(h, d, english())
    confirm(h, d, p)
    tasks(d)
    [(tid, change)] = list(d.known.items())
    d.results(op("task", tid, {**change["data"], "title": "My own title"}, base=change["version"]))
    r = h.client.post(f"{API}/{p['id']}/undo", headers=d.headers)
    assert r.status_code == 409 and r.json()["error"]["code"] == "undo_conflict"
    assert [t["title"] for t in tasks(d)] == ["My own title"]


def test_undo_goal_with_milestones_and_memory(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    goal, memory = propose(
        h,
        d,
        action("create_goal", {"title": "Learn Spanish", "milestones": ["A1", "A2"]}),
        action("create_memory", {"memory_type": "preference", "content": "Studies after dinner"}),
    )
    confirm(h, d, goal)
    confirm(h, d, memory)
    d.sync_down()
    assert len(d.known) == 3 and count(h, AiMemory) == 1
    h.client.post(f"{API}/{goal['id']}/undo", headers=d.headers)
    h.client.post(f"{API}/{memory['id']}/undo", headers=d.headers)
    d.sync_down()
    assert d.known == {} and count(h, AiMemory) == 0


# ---- outcomes ------------------------------------------------------------------------------


def test_outcomes_count_what_happened_without_judging_it(h: AuthHarness) -> None:
    d = device(h)
    consent(h, d)
    a, b, c = propose(
        h,
        d,
        english(),
        english(title="Read", start_minute=600, end_minute=630),
        english(title="Walk", start_minute=700, end_minute=730),
    )
    v = validate(h, d, edit(h, d, a, priority="high").json()).json()
    confirm(h, d, v)
    confirm(h, d, b)
    h.client.post(f"{API}/{c['id']}/reject", headers=d.headers)
    tasks(d)
    done_id = next(k for k, ch in d.known.items() if ch["data"]["title"] == "Read")
    ch = d.known[done_id]
    d.results(
        op(
            "task",
            done_id,
            {**ch["data"], "status": "completed", "completed_at": utcnow().isoformat()},
            base=ch["version"],
        )
    )
    o = h.client.get(f"{API}/outcomes", headers=d.headers).json()
    assert o == {
        "proposed": 3,
        "executed": 2,
        "edited_before_execution": 1,
        "rejected": 1,
        "expired": 0,
        "conflict_or_failed": 0,
        "undone": 0,
        "tasks_completed_after": 1,
        "tasks_rescheduled_again": 0,
    }
