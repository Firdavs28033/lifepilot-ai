"""Deterministic analytics (no model involved). Shared fixture also used by the mobile tests."""

from __future__ import annotations

import json
from datetime import date
from pathlib import Path

from app.modules.intelligence import analytics
from app.modules.intelligence.analytics import LifeData, Period, period_for

FIXTURE = json.loads((Path(__file__).parent / "fixtures" / "analytics_shared.json").read_text())
AS_OF = date.fromisoformat(FIXTURE["as_of"])


def life(**overrides: list) -> LifeData:
    base = {
        "tasks": FIXTURE["tasks"],
        "goals": [],
        "milestones": [],
        "habits": FIXTURE["habits"],
        "records": FIXTURE["records"],
    }
    base.update(overrides)
    return LifeData(**base)


def test_shared_fixture_daily_task_metrics() -> None:
    m = analytics.task_metrics(life(), period_for("daily", AS_OF), AS_OF)
    for key, value in FIXTURE["expected"]["daily"].items():
        assert m[key] == value, key
    assert m["provenance"] == "user_reported"
    assert m["postponements"] == "not_observable"
    assert [t["id"] for t in m["unfinished_earlier"]] == ["t4"]


def test_shared_fixture_streaks_and_weekly_habits() -> None:
    week = period_for("weekly", AS_OF)
    assert (week.start, week.end) == (date(2026, 11, 16), date(2026, 11, 22))
    h = analytics.habit_metrics(life(), week, AS_OF)
    for key, value in FIXTURE["expected"]["week_mon_habits"].items():
        assert h[key] == value, key
    streaks = {x["id"]: x["current_streak"] for x in h["habits"]}
    assert streaks == FIXTURE["expected"]["streaks"]
    # Same formula as the app: unrecorded days are unknown, so they are not in the denominator.
    assert h["consistency"] == round(5 / 6, 4)
    assert h["recorded_share"] == round(6 / 9, 4)


def test_zero_data_is_unknown_not_zero() -> None:
    empty = LifeData([], [], [], [], [])
    m = analytics.task_metrics(empty, period_for("daily", AS_OF), AS_OF)
    assert m["planned"] == 0 and m["completion_rate"] is None
    h = analytics.habit_metrics(empty, period_for("weekly", AS_OF), AS_OF)
    assert h["consistency"] is None and h["scheduled"] == 0
    snap = analytics.snapshot(empty, period_for("weekly", AS_OF), AS_OF)
    assert snap["previous_period"] is None  # no unsupported comparison
    assert snap["patterns"] == []


def test_period_boundaries() -> None:
    assert period_for("weekly", date(2026, 11, 22), week_start=7).start == date(2026, 11, 22)
    assert period_for("weekly", date(2026, 11, 22)).start == date(2026, 11, 16)
    feb = period_for("monthly", date(2028, 2, 10))
    assert (feb.start, feb.end) == (date(2028, 2, 1), date(2028, 2, 29))
    assert period_for("monthly", date(2026, 1, 5)).previous().start == date(2025, 12, 1)
    assert Period("daily", AS_OF, AS_OF).previous().start == date(2026, 11, 20)


def test_future_days_are_not_counted_as_unrecorded() -> None:
    h = analytics.habit_metrics(life(), period_for("weekly", AS_OF), AS_OF)
    # Sunday the 22nd is after as_of: not scheduled yet, not unknown.
    assert h["scheduled"] == 9


def test_patterns_respect_thresholds() -> None:
    few = analytics.patterns(life(), AS_OF)
    assert all(p["kind"] != "planned_vs_completed" for p in few)  # only 2 days with tasks
    many = [
        {
            "id": f"x{i}",
            "title": "T",
            "scheduled_date": f"2026-11-{10 + i:02d}",
            "start_minute": 480,
            "end_minute": 1140,
            "priority": "low",
            "category": "work",
            "status": "completed" if i % 2 else "open",
        }
        for i in range(6)
    ]
    found = {p["kind"]: p for p in analytics.patterns(life(tasks=many), AS_OF)}
    gap = found["planned_vs_completed"]
    assert gap["observations"] == 6 and gap["planned"] == 6 and gap["completed"] == 3
    assert gap["provenance"] == "inferred"
    assert len(found["overloaded_days"]["dates"]) == 6  # 660 planned minutes each


def test_goal_without_recent_milestone_and_planned_time_label() -> None:
    goals = [{"id": "g1", "title": "Learn English", "status": "active", "target_date": None}]
    ms = [
        {
            "id": "m1",
            "goal_id": "g1",
            "title": "A1",
            "is_done": True,
            "completed_at": "2026-10-01T10:00:00+00:00",
            "sort_order": 0,
        },
        {
            "id": "m2",
            "goal_id": "g1",
            "title": "A2",
            "is_done": False,
            "completed_at": None,
            "sort_order": 1,
        },
    ]
    found = analytics.patterns(life(goals=goals, milestones=ms), AS_OF)
    stale = [p for p in found if p["kind"] == "goal_without_recent_milestone"]
    assert stale and "other effort is unknown" in stale[0]["note"]
    snap = analytics.snapshot(life(goals=goals, milestones=ms), period_for("daily", AS_OF), AS_OF)
    assert snap["goals"]["goals"][0]["milestone_progress"] == 0.5
    assert any("not time actually worked" in n for n in snap["data_notes"])
