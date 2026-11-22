"""Provider-independent AI gateway types (docs/AI_ENGINE_ARCHITECTURE.md §2).

Domain code builds an `AIRequest` and receives an `AIResult`; it never sees vendor types.
Every provider failure is mapped to one of the normalized `ProviderError` kinds.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Literal, Protocol

Role = Literal["user", "assistant"]


@dataclass(frozen=True)
class AIMessage:
    role: Role
    content: str


@dataclass(frozen=True)
class AIRequest:
    system: str
    messages: list[AIMessage]
    max_output_tokens: int
    # JSON schema for structured output (strict object). None = free text.
    json_schema: dict[str, Any] | None = None
    # "light" routes to AI_LIGHT_MODEL when configured.
    tier: Literal["standard", "light"] = "standard"


@dataclass(frozen=True)
class AIResult:
    text: str
    model: str
    input_tokens: int
    output_tokens: int
    parsed: dict[str, Any] | None = None
    # Provider-reported identifier (kept for support; contains no content).
    provider_reference: str | None = None
    extra: dict[str, Any] = field(default_factory=dict)


ErrorKind = Literal[
    "not_configured",
    "unavailable",
    "timeout",
    "rate_limited",
    "refused",
    "invalid_output",
    "bad_request",
    "auth",
]


class ProviderError(Exception):
    """Normalized provider failure. `kind` is safe to show/log; details are not returned."""

    def __init__(self, kind: ErrorKind, *, retryable: bool = False) -> None:
        super().__init__(kind)
        self.kind = kind
        self.retryable = retryable


class AIProvider(Protocol):
    name: str

    async def generate(self, request: AIRequest) -> AIResult: ...
