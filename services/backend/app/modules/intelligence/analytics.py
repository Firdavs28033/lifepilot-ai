"""Deterministic life analytics (docs/AI_ANALYTICS.md). No model output is ever used here.

Input is the user's synchronized data as plain dicts (from `SyncService.export()`), so the
functions are pure and easy to test. Conventions:

* Task and habit dates are floating local dates (`YYYY-MM-DD`), exactly as the app stores
  them; "today" is resolved in the user's time zone by the caller (`as_of`).
* A rate is ``None`` when its denominator is 0 ("unknown"), never 0.
* Every fact is labelled with provenance: tasks and habit records are **user_reported**
  (marked in the app), nothing here is **verified**; patterns are **inferred**.
* Planned time is the sum of scheduled task durations and is labelled as *planned*, never
  as worked time.
"""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass
from datetime import date, timedelta
from typing import Any, Literal

PeriodType = Literal["daily", "weekly", "monthly"]

# Minimum observations before a pattern is reported (docs/AI_ANALYTICS.md §6).
MIN_PATTERN_OBSERVATIONS = 5
MIN_WEEKDAY_OBSERVATIONS = 3
OVERLOAD_PLANNED_MINUTES = 600  # more than 10 planned hours in one day
OVERLOAD_TASK_COUNT = 8
GOAL_STALE_DAYS = 14
MAX_PERIOD_ITEMS = 50


@dataclass(frozen=True)
class LifeData:
    tasks: list[dict[str, Any]]
    goals: list[dict[str, Any]]
    milestones: list[dict[str, Any]]
    habits: list[dict[str, Any]]
    records: list[dict[str, Any]]

    @classmethod
    def from_export(cls, export: dict[str, list[dict[str, Any]]]) -> LifeData:
        return cls(
            tasks=export.get("task", []),
            goals=export.get("goal", []),
            milestones=export.get("milestone", []),
            habits=export.get("habit", []),
            records=export.get("habit_record", []),
        )


@dataclass(frozen=True)
class Period:
    type: PeriodType
    start: date
    end: date  # inclusive

    def days(self) -> list[date]:
        return [self.start + timedelta(days=i) for i in range((self.end - self.start).days + 1)]

    def previous(self) -> Period:
        if self.type == "daily":
            return period_for("daily", self.start - timedelta(days=1))
        if self.type == "weekly":
            return period_for("weekly", self.start - timedelta(days=7))
        return period_for("monthly", self.start - timedelta(days=1))


def period_for(kind: PeriodType, day: date, *, week_start: int = 1) -> Period:
    """Daily = that day; weekly = the 7 days from the week start (1 = Monday … 7 = Sunday)
    containing ``day``; monthly = the calendar month."""
    if kind == "daily":
        return Period("daily", day, day)
    if kind == "weekly":
        offset = (day.isoweekday() - week_start) % 7
        start = day - timedelta(days=offset)
        return Period("weekly", start, start + timedelta(days=6))
    start = day.replace(day=1)
    nxt = (start + timedelta(days=32)).replace(day=1)
    return Period("monthly", start, nxt - timedelta(days=1))


def _d(value: str | None) -> date | None:
    return date.fromisoformat(value[:10]) if value else None


def _rate(numerator: int, denominator: int) -> float | None:
    return round(numerator / denominator, 4) if denominator else None


# ---- tasks -------------------------------------------------------------------------------


def task_metrics(data: LifeData, period: Period, as_of: date) -> dict[str, Any]:
    in_period = [t for t in data.tasks if period.start <= _d(t["scheduled_date"]) <= period.end]  # type: ignore[operator]
    completed = [t for t in in_period if t["status"] == "completed"]
    high = [t for t in in_period if t["priority"] == "high"]
    high_done = [t for t in high if t["status"] == "completed"]
    with_duration = [t for t in in_period if t.get("end_minute") is not None]
    planned_minutes = sum(t["end_minute"] - t["start_minute"] for t in with_duration)
    by_day: dict[date, list[dict[str, Any]]] = defaultdict(list)
    for t in in_period:
        by_day[_d(t["scheduled_date"])].append(t)  # type: ignore[index]
    days = [
        {
            "date": day.isoformat(),
            "planned": len(by_day[day]),
            "completed": sum(1 for t in by_day[day] if t["status"] == "completed"),
            "completion_rate": _rate(
                sum(1 for t in by_day[day] if t["status"] == "completed"), len(by_day[day])
            ),
            "planned_minutes": sum(
                t["end_minute"] - t["start_minute"]
                for t in by_day[day]
                if t.get("end_minute") is not None
            ),
        }
        for day in period.days()
    ]
    open_past = [
        {"id": t["id"], "title": t["title"], "scheduled_date": t["scheduled_date"]}
        for t in data.tasks
        if t["status"] == "open"
        and _d(t["scheduled_date"]) < min(as_of, period.end + timedelta(days=1))  # type: ignore[operator]
    ]
    return {
        "provenance": "user_reported",
        "planned": len(in_period),
        "completed": len(completed),
        "incomplete": len(in_period) - len(completed),
        "completion_rate": _rate(len(completed), len(in_period)),
        "high_priority_planned": len(high),
        "high_priority_completed": len(high_done),
        "high_priority_completion_rate": _rate(len(high_done), len(high)),
        # Planned (scheduled) time only — not time actually worked.
        "planned_minutes": planned_minutes,
        "tasks_without_duration": len(in_period) - len(with_duration),
        "by_day": days,
        # The period's tasks themselves (capped), so reviews can name them and cite ids.
        "items": [
            {
                "id": t["id"],
                "title": t["title"],
                "date": t["scheduled_date"],
                "status": t["status"],
                "priority": t["priority"],
            }
            for t in sorted(in_period, key=lambda t: (t["scheduled_date"], t["start_minute"]))[
                :MAX_PERIOD_ITEMS
            ]
        ],
        "unfinished_earlier": sorted(open_past, key=lambda t: t["scheduled_date"])[-10:],
        # The app keeps no reschedule history, so postponements cannot be counted.
        "postponements": "not_observable",
    }


# ---- habits ------------------------------------------------------------------------------


def _scheduled(habit: dict[str, Any], day: date) -> bool:
    start = _d(habit["start_date"])
    return (
        habit["status"] == "active"
        and start is not None
        and day >= start
        and bool(habit["schedule_mask"] & (1 << (day.isoweekday() - 1)))
    )


def _records_by_habit(data: LifeData) -> dict[str, dict[date, str]]:
    out: dict[str, dict[date, str]] = defaultdict(dict)
    for r in data.records:
        out[r["habit_id"]][_d(r["record_date"])] = r["status"]  # type: ignore[index]
    return out


def current_streak(habit: dict[str, Any], marks: dict[date, str], today: date) -> int:
    """Consecutive scheduled days marked done, counting back from ``today``. Today not yet
    marked does not break the streak (same rule as the mobile app, Habit.currentStreak)."""
    streak, day = 0, today
    start = _d(habit["start_date"])
    for i in range(400):
        if start is None or day < start:
            break
        if _scheduled(habit, day):
            status = marks.get(day)
            if status == "done":
                streak += 1
            elif i != 0:
                break
        day -= timedelta(days=1)
    return streak


def habit_metrics(data: LifeData, period: Period, as_of: date) -> dict[str, Any]:
    marks = _records_by_habit(data)
    last_day = min(period.end, as_of)
    habits = []
    totals = {"scheduled": 0, "done": 0, "missed": 0, "unrecorded": 0}
    for h in data.habits:
        if h["status"] != "active":
            continue
        counts = {"scheduled": 0, "done": 0, "missed": 0, "unrecorded": 0}
        for day in period.days():
            if day > last_day or not _scheduled(h, day):
                continue
            counts["scheduled"] += 1
            status = marks[h["id"]].get(day)
            counts[
                "done" if status == "done" else "missed" if status == "missed" else "unrecorded"
            ] += 1
        for k in totals:
            totals[k] += counts[k]
        habits.append(
            {
                "id": h["id"],
                "title": h["title"],
                **counts,
                # Same formula as the app's Insights: done ÷ (done + missed). Unrecorded days
                # are unknown and not counted (they are reported separately).
                "consistency": _rate(counts["done"], counts["done"] + counts["missed"]),
                "current_streak": current_streak(h, marks[h["id"]], as_of),
            }
        )
    return {
        "provenance": "user_reported",
        **totals,
        "consistency": _rate(totals["done"], totals["done"] + totals["missed"]),
        "recorded_share": _rate(totals["done"] + totals["missed"], totals["scheduled"]),
        "habits": habits,
    }


# ---- goals -------------------------------------------------------------------------------


def goal_metrics(data: LifeData, period: Period) -> dict[str, Any]:
    by_goal: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for m in data.milestones:
        by_goal[m["goal_id"]].append(m)
    goals = []
    for g in data.goals:
        ms = by_goal[g["id"]]
        done_in_period = [
            m
            for m in ms
            if m.get("completed_at") and period.start <= _d(m["completed_at"]) <= period.end  # type: ignore[operator]
        ]
        goals.append(
            {
                "id": g["id"],
                "title": g["title"],
                "status": g["status"],
                "target_date": g.get("target_date"),
                "milestones_total": len(ms),
                "milestones_done": sum(1 for m in ms if m["is_done"]),
                "milestone_progress": _rate(sum(1 for m in ms if m["is_done"]), len(ms)),
                "milestones_completed_in_period": len(done_in_period),
            }
        )
    active = [g for g in goals if g["status"] == "active"]
    return {
        "provenance": "user_reported",
        "active": len(active),
        "completed": sum(1 for g in goals if g["status"] == "completed"),
        "milestones_completed_in_period": sum(g["milestones_completed_in_period"] for g in goals),
        "goals": active,
    }


# ---- patterns ----------------------------------------------------------------------------


def patterns(data: LifeData, as_of: date, window_days: int = 28) -> list[dict[str, Any]]:
    """Observed patterns with sample sizes. Only reported above documented thresholds;
    always labelled ``inferred`` and phrased as observations, never as causes."""
    window = Period("daily", as_of - timedelta(days=window_days - 1), as_of)
    found: list[dict[str, Any]] = []
    tasks = task_metrics(data, Period("weekly", window.start, window.end), as_of)
    planned_days = [d for d in tasks["by_day"] if d["planned"] > 0]
    if len(planned_days) >= MIN_PATTERN_OBSERVATIONS:
        done = sum(d["completed"] for d in planned_days)
        planned = sum(d["planned"] for d in planned_days)
        found.append(
            {
                "kind": "planned_vs_completed",
                "provenance": "inferred",
                "observations": len(planned_days),
                "period": [window.start.isoformat(), window.end.isoformat()],
                "planned": planned,
                "completed": done,
                "rate": _rate(done, planned),
            }
        )
    overloaded = [
        d["date"]
        for d in planned_days
        if d["planned_minutes"] > OVERLOAD_PLANNED_MINUTES or d["planned"] > OVERLOAD_TASK_COUNT
    ]
    if overloaded:
        found.append(
            {
                "kind": "overloaded_days",
                "provenance": "inferred",
                "observations": len(planned_days),
                "dates": overloaded[-7:],
                "rule": (
                    f"> {OVERLOAD_PLANNED_MINUTES} planned minutes"
                    f" or > {OVERLOAD_TASK_COUNT} tasks"
                ),
            }
        )
    marks = _records_by_habit(data)
    for h in data.habits:
        if h["status"] != "active":
            continue
        per_weekday: dict[int, list[int]] = defaultdict(lambda: [0, 0])  # [done, scheduled]
        for day in window.days():
            if _scheduled(h, day) and day < as_of:
                per_weekday[day.isoweekday()][1] += 1
                if marks[h["id"]].get(day) == "done":
                    per_weekday[day.isoweekday()][0] += 1
        observed = {w: v for w, v in per_weekday.items() if v[1] >= MIN_WEEKDAY_OBSERVATIONS}
        if sum(v[1] for v in observed.values()) >= MIN_PATTERN_OBSERVATIONS and observed:
            found.append(
                {
                    "kind": "habit_by_weekday",
                    "provenance": "inferred",
                    "habit_id": h["id"],
                    "habit": h["title"],
                    "weekdays": {
                        str(w): {"done": v[0], "scheduled": v[1]}
                        for w, v in sorted(observed.items())
                    },
                }
            )
    stale_since = as_of - timedelta(days=GOAL_STALE_DAYS)
    for g in goal_metrics(data, Period("daily", stale_since, as_of))["goals"]:
        if (
            g["milestones_total"] > g["milestones_done"]
            and g["milestones_completed_in_period"] == 0
        ):
            found.append(
                {
                    "kind": "goal_without_recent_milestone",
                    "provenance": "inferred",
                    "goal_id": g["id"],
                    "goal": g["title"],
                    "days": GOAL_STALE_DAYS,
                    "note": "Only milestone completions are recorded; other effort is unknown.",
                }
            )
    return found


# ---- snapshot ----------------------------------------------------------------------------


def snapshot(data: LifeData, period: Period, as_of: date) -> dict[str, Any]:
    """The factual basis of a review. Produced only by this module."""
    previous = period.previous()
    prev_tasks = task_metrics(data, previous, as_of)
    prev_habits = habit_metrics(data, previous, as_of)
    has_previous = prev_tasks["planned"] > 0 or prev_habits["scheduled"] > 0
    return {
        "period": {
            "type": period.type,
            "start": period.start.isoformat(),
            "end": period.end.isoformat(),
        },
        "as_of": as_of.isoformat(),
        "tasks": task_metrics(data, period, as_of),
        "habits": habit_metrics(data, period, as_of),
        "goals": goal_metrics(data, period),
        "patterns": patterns(data, as_of) if period.type != "daily" else [],
        "previous_period": (
            {
                "start": previous.start.isoformat(),
                "end": previous.end.isoformat(),
                "task_completion_rate": prev_tasks["completion_rate"],
                "habit_consistency": prev_habits["consistency"],
            }
            if has_previous
            else None
        ),
        "data_notes": [
            "Task completion means the user marked the task done in LifePilot; it is not "
            "independent proof the activity happened.",
            "A scheduled habit day without a check-in is unrecorded (unknown), not missed.",
            "Planned minutes are scheduled time, not time actually worked.",
        ],
    }
