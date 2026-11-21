"""Simulated sync clients ("devices") for API and integration tests."""

from __future__ import annotations

import uuid
from datetime import date
from typing import Any

from fastapi.testclient import TestClient

from app.modules.habits.sync import habit_record_id


def task_data(title: str = "Write report", **overrides: Any) -> dict[str, Any]:
    data = {
        "title": title,
        "description": None,
        "notes": None,
        "scheduled_date": "2026-11-21",
        "start_minute": 540,
        "end_minute": 600,
        "priority": "medium",
        "category": "work",
        "status": "open",
        "completed_at": None,
        "created_at": "2026-11-21T08:00:00+00:00",
        "updated_at": "2026-11-21T08:00:00+00:00",
    }
    data.update(overrides)
    return data


def goal_data(title: str = "Run a marathon", **overrides: Any) -> dict[str, Any]:
    data = {
        "title": title,
        "description": None,
        "category": "health",
        "target_date": None,
        "status": "active",
        "completed_at": None,
    }
    data.update(overrides)
    return data


def milestone_data(goal_id: str, title: str = "10 km", sort_order: int = 0) -> dict[str, Any]:
    return {
        "goal_id": goal_id,
        "title": title,
        "is_done": False,
        "completed_at": None,
        "sort_order": sort_order,
    }


def habit_data(title: str = "Read") -> dict[str, Any]:
    return {
        "title": title,
        "description": None,
        "schedule_mask": 127,
        "start_date": "2026-11-01",
        "status": "active",
    }


def record_id(habit_id: str, day: str) -> str:
    return str(habit_record_id(uuid.UUID(habit_id), date.fromisoformat(day)))


def record_data(habit_id: str, day: str, status: str = "done") -> dict[str, Any]:
    return {"habit_id": habit_id, "record_date": day, "status": status, "recorded_at": None}


def op(
    entity_type: str,
    entity_id: str,
    data: dict[str, Any] | None = None,
    *,
    base: int = 0,
    kind: str = "upsert",
    operation_id: str | None = None,
) -> dict[str, Any]:
    out: dict[str, Any] = {
        "operation_id": operation_id or str(uuid.uuid4()),
        "entity_type": entity_type,
        "entity_id": entity_id,
        "op": kind,
        "base_version": base,
    }
    if data is not None:
        out["data"] = data
    return out


def new_id() -> str:
    return str(uuid.uuid4())


class Device:
    """One signed-in device: its own session, cursor and known versions."""

    def __init__(self, client: TestClient, access_token: str) -> None:
        self.client = client
        self.headers = {"Authorization": f"Bearer {access_token}"}
        self.cursor = 0
        self.known: dict[str, dict[str, Any]] = {}

    def push(self, *operations: dict[str, Any]) -> Any:
        return self.client.post(
            "/api/v1/sync/push",
            json={"protocol": 1, "operations": list(operations)},
            headers=self.headers,
        )

    def results(self, *operations: dict[str, Any]) -> list[dict[str, Any]]:
        response = self.push(*operations)
        assert response.status_code == 200, response.text
        return response.json()["results"]

    def pull(self, limit: int = 200) -> Any:
        return self.client.get(
            "/api/v1/sync/pull",
            params={"cursor": self.cursor, "limit": limit},
            headers=self.headers,
        )

    def sync_down(self, limit: int = 200) -> list[dict[str, Any]]:
        """Pulls every page, tracking versions like the app does."""
        seen: list[dict[str, Any]] = []
        while True:
            response = self.pull(limit)
            assert response.status_code == 200, response.text
            body = response.json()
            for change in body["changes"]:
                seen.append(change)
                if change["deleted"]:
                    self.known.pop(change["entity_id"], None)
                else:
                    self.known[change["entity_id"]] = change
            self.cursor = body["next_cursor"]
            if not body["has_more"]:
                return seen

    def version(self, entity_id: str) -> int:
        return self.known[entity_id]["version"]
