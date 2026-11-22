"""Scripted provider for automated tests. Refused in production (Settings validation).

It never pretends to be intelligent: it returns exactly what a test queued, records every
request it received (so tests can assert what context was sent), and can simulate failures.
"""

from __future__ import annotations

import json
from collections import deque
from typing import Any

from app.modules.intelligence.gateway import AIRequest, AIResult, ProviderError


class FakeProvider:
    name = "fake"

    def __init__(self) -> None:
        self.requests: list[AIRequest] = []
        self._queue: deque[dict[str, Any] | str | ProviderError] = deque()

    def queue_json(self, payload: dict[str, Any]) -> None:
        self._queue.append(payload)

    def queue_text(self, text: str) -> None:
        self._queue.append(text)

    def queue_error(self, error: ProviderError) -> None:
        self._queue.append(error)

    async def generate(self, request: AIRequest) -> AIResult:
        self.requests.append(request)
        if not self._queue:
            raise ProviderError("unavailable")
        item = self._queue.popleft()
        if isinstance(item, ProviderError):
            raise item
        text = item if isinstance(item, str) else json.dumps(item)
        parsed: dict[str, Any] | None = None
        if request.json_schema is not None:
            try:
                value = json.loads(text)
            except json.JSONDecodeError as exc:
                raise ProviderError("invalid_output") from exc
            parsed = value if isinstance(value, dict) else None
        return AIResult(
            text=text,
            parsed=parsed,
            model="fake-model",
            input_tokens=sum(len(m.content) for m in request.messages) // 4
            + len(request.system) // 4,
            output_tokens=len(text) // 4,
        )
