"""PersonalContextBuilder (docs/AI_CONTEXT_BUILDER.md).

Builds the bounded, consent-filtered context for one AI request. Guarantees enforced in code:

* Only the authenticated user's rows are read (every query is scoped by ``user_id``).
* Categories the user has not permitted are never loaded.
* Lists are capped and free text is truncated; task notes are never included.
* Every section carries provenance; the bundle carries freshness (server revision and time)
  and a note that changes not yet synced from a device are not visible.
"""

from __future__ import annotations

import json
import uuid
from dataclasses import dataclass, field
from datetime import date, timedelta
from typing import Any, Literal

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.infrastructure.database import utcnow
from app.modules.intelligence import analytics
from app.modules.intelligence.models import AiMemory, AiPreferences
from app.modules.sync.service import SyncService

Purpose = Literal["chat", "review", "planning", "goal"]

MAX_TASKS = 25
MAX_GOALS = 10
MAX_MILESTONES_PER_GOAL = 8
MAX_HABITS = 15
MAX_MEMORIES = 20
TEXT_CAP = 200


def _cap(text: str | None) -> str | None:
    if text is None:
        return None
    return text if len(text) <= TEXT_CAP else text[: TEXT_CAP - 1] + "…"


@dataclass
class ContextBundle:
    data: dict[str, Any]
    categories_used: list[str]
    freshness: dict[str, Any]
    # Ids the model may reference (tasks, goals, habits, milestones) — used to validate output.
    entity_ids: set[str] = field(default_factory=set)
    life: analytics.LifeData | None = None


class PersonalContextBuilder:
    def __init__(self, db: AsyncSession, user_id: uuid.UUID, prefs: AiPreferences) -> None:
        self._db = db
        self._user_id = user_id
        self._allowed = set(prefs.permitted_categories or [])
        self._memory_on = bool(prefs.memory_enabled) and "memory" in self._allowed
        self._prefs = prefs

    def allows(self, category: str) -> bool:
        return category in self._allowed

    async def life_data(self) -> analytics.LifeData:
        """The user's synced data, with non-permitted categories emptied."""
        export = await SyncService(self._db, self._user_id).export()
        if not self.allows("tasks"):
            export["task"] = []
        if not self.allows("goals"):
            export["goal"], export["milestone"] = [], []
        if not self.allows("habits"):
            export["habit"], export["habit_record"] = [], []
        return analytics.LifeData.from_export(export)

    async def memories(self) -> list[dict[str, Any]]:
        if not self._memory_on:
            return []
        now = utcnow()
        rows = (
            await self._db.execute(
                select(AiMemory)
                .where(
                    AiMemory.user_id == self._user_id,
                    AiMemory.user_confirmed.is_(True),
                )
                .order_by(AiMemory.updated_at.desc())
                .limit(MAX_MEMORIES * 2)
            )
        ).scalars()
        return [
            {"type": m.memory_type, "content": m.content, "provenance": "user_reported"}
            for m in rows
            if m.expires_at is None or m.expires_at > now
        ][:MAX_MEMORIES]

    async def build(self, purpose: Purpose, *, as_of: date, budget_chars: int) -> ContextBundle:
        life = await self.life_data()
        used = sorted(c for c in self._allowed if c in ("tasks", "goals", "habits"))
        data: dict[str, Any] = {"today": as_of.isoformat(), "weekday": as_of.isoweekday()}
        ids: set[str] = set()

        if self.allows("tasks"):
            horizon = as_of + timedelta(days=7)
            relevant = [
                t for t in life.tasks if as_of <= date.fromisoformat(t["scheduled_date"]) <= horizon
            ]
            relevant.sort(key=lambda t: (t["scheduled_date"], t["start_minute"]))
            earlier = [
                t
                for t in life.tasks
                if t["status"] == "open" and date.fromisoformat(t["scheduled_date"]) < as_of
            ]
            earlier.sort(key=lambda t: t["scheduled_date"], reverse=True)
            data["tasks"] = {
                "provenance": "user_reported",
                "upcoming": [self._task(t) for t in relevant[:MAX_TASKS]],
                "unfinished_earlier": [self._task(t) for t in earlier[:10]],
            }
            ids |= {t["id"] for t in relevant[:MAX_TASKS] + earlier[:10]}

        if self.allows("goals"):
            by_goal: dict[str, list[dict[str, Any]]] = {}
            for m in life.milestones:
                by_goal.setdefault(m["goal_id"], []).append(m)
            goals = [g for g in life.goals if g["status"] == "active"][:MAX_GOALS]
            data["goals"] = {
                "provenance": "user_reported",
                "active": [
                    {
                        "id": g["id"],
                        "title": g["title"],
                        "description": _cap(g.get("description")),
                        "target_date": g.get("target_date"),
                        "milestones": [
                            {"id": m["id"], "title": m["title"], "done": m["is_done"]}
                            for m in sorted(
                                by_goal.get(g["id"], []), key=lambda m: m["sort_order"]
                            )[:MAX_MILESTONES_PER_GOAL]
                        ],
                    }
                    for g in goals
                ],
            }
            ids |= {g["id"] for g in goals}
            ids |= {m["id"] for g in goals for m in by_goal.get(g["id"], [])}

        if self.allows("habits"):
            week = analytics.period_for("weekly", as_of)
            habit_stats = analytics.habit_metrics(life, week, as_of)
            data["habits"] = {
                "provenance": "user_reported",
                "this_week": habit_stats["habits"][:MAX_HABITS],
            }
            ids |= {h["id"] for h in habit_stats["habits"][:MAX_HABITS]}

        if purpose in ("chat", "planning") and (self.allows("tasks") or self.allows("habits")):
            week = analytics.period_for("weekly", as_of)
            data["this_week_metrics"] = {
                "tasks": {
                    k: v
                    for k, v in analytics.task_metrics(life, week, as_of).items()
                    if k not in ("by_day", "unfinished_earlier", "items")
                },
            }

        if self.allows("preferences"):
            data["preferences"] = {
                "coaching_style": self._prefs.coaching_style,
                "provenance": "user_reported",
            }
            used.append("preferences")

        memories = await self.memories()
        if memories:
            data["memories"] = memories
            used.append("memory")

        revision, changed_at = await SyncService(self._db, self._user_id).last_change()
        freshness = {
            "server_revision": revision,
            "last_synced_change_at": changed_at.isoformat() if changed_at else None,
            "note": "Only data synced to your account is visible; changes still on a device "
            "are not included.",
        }
        data["data_limits"] = freshness["note"]
        self._fit(data, budget_chars)
        return ContextBundle(
            data=data,
            categories_used=sorted(set(used)),
            freshness=freshness,
            entity_ids=ids,
            life=life,
        )

    @staticmethod
    def _task(t: dict[str, Any]) -> dict[str, Any]:
        return {
            "id": t["id"],
            "title": t["title"],
            "description": _cap(t.get("description")),
            "date": t["scheduled_date"],
            "start_minute": t["start_minute"],
            "end_minute": t.get("end_minute"),
            "priority": t["priority"],
            "category": t["category"],
            "status": t["status"],
        }

    @staticmethod
    def _fit(data: dict[str, Any], budget_chars: int) -> None:
        """Shrinks the longest lists until the serialized context fits the budget."""

        def size() -> int:
            return len(json.dumps(data, ensure_ascii=False, default=str))

        lists = [
            ("tasks", "upcoming"),
            ("tasks", "unfinished_earlier"),
            ("habits", "this_week"),
            ("goals", "active"),
        ]
        while size() > budget_chars:
            candidates = [(len(data[a][b]), a, b) for a, b in lists if a in data and data[a].get(b)]
            if not candidates:
                data.pop("memories", None)
                return
            _, a, b = max(candidates)
            data[a][b] = data[a][b][: max(0, len(data[a][b]) // 2)]
