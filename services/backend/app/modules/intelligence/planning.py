"""Deterministic plan validation (docs/AI_ACTION_PROTOCOL.md §5).

The model may suggest tasks and reschedules; only suggestions that pass these checks become
proposals:
* timed (start and end) and inside the user's available window,
* no overlap with existing timed tasks of that day or with other accepted suggestions,
* no duplicate of an existing task title on that day,
* only for the planned day.
"""

from __future__ import annotations

from datetime import date
from typing import Any


def validate_day_plan(
    day: date,
    window: tuple[int, int],
    existing: list[dict[str, Any]],
    suggestions: list[tuple[str, dict[str, Any]]],
) -> tuple[list[int], list[tuple[int, str]]]:
    """Returns (indexes of accepted suggestions, [(index, reason)] of rejected ones)."""
    start_w, end_w = window
    busy: list[tuple[int, int, str | None]] = [
        (t["start_minute"], t["end_minute"], t["id"])
        for t in existing
        if t["scheduled_date"] == day.isoformat() and t.get("end_minute") is not None
    ]
    titles = {
        t["title"].strip().lower() for t in existing if t["scheduled_date"] == day.isoformat()
    }
    accepted: list[int] = []
    rejected: list[tuple[int, str]] = []
    for i, (kind, payload) in enumerate(suggestions):
        if kind not in ("create_task", "reschedule_task"):
            rejected.append((i, "unsupported_in_plan"))
            continue
        if payload.get("scheduled_date") != day.isoformat():
            rejected.append((i, "wrong_day"))
            continue
        start, end = payload.get("start_minute"), payload.get("end_minute")
        if start is None or end is None:
            rejected.append((i, "no_duration"))
            continue
        if start < start_w or end > end_w or end <= start:
            rejected.append((i, "outside_availability"))
            continue
        moving = payload.get("task_id")  # None for a new task
        # A rescheduled task may overlap its own old slot; new tasks overlap everything.
        if any(s < end and start < e for s, e, tid in busy if moving is None or tid != moving):
            rejected.append((i, "overlap"))
            continue
        if kind == "create_task" and payload.get("title", "").strip().lower() in titles:
            rejected.append((i, "duplicate"))
            continue
        if moving is not None:
            busy = [b for b in busy if b[2] != moving]
        busy.append((start, end, moving))
        if kind == "create_task":
            titles.add(payload["title"].strip().lower())
        accepted.append(i)
    return accepted, rejected
