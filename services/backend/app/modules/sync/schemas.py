"""Sync protocol v1 envelopes (docs/SYNC_PROTOCOL.md)."""

from __future__ import annotations

import uuid
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field

MAX_OPERATIONS = 100
MAX_PULL_LIMIT = 500
DEFAULT_PULL_LIMIT = 200
MAX_BODY_BYTES = 1024 * 1024


class PushOperation(BaseModel):
    model_config = ConfigDict(extra="forbid")

    operation_id: uuid.UUID
    # Validated per operation (an unknown type is a per-operation rejection).
    entity_type: str = Field(max_length=20)
    entity_id: uuid.UUID
    op: Literal["upsert", "delete"]
    base_version: int = Field(ge=0)
    data: dict[str, Any] | None = None


class PushRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    protocol: Literal[1]
    operations: list[PushOperation] = Field(min_length=1, max_length=MAX_OPERATIONS)


class ServerState(BaseModel):
    version: int
    deleted: bool
    data: dict[str, Any] | None


class OperationResult(BaseModel):
    operation_id: uuid.UUID
    status: Literal["applied", "already_applied", "conflict", "rejected", "retry"]
    version: int | None = None
    reason: str | None = None
    server: ServerState | None = None


class PushResponse(BaseModel):
    results: list[OperationResult]
    server_revision: int


class Change(BaseModel):
    entity_type: str
    entity_id: uuid.UUID
    version: int
    deleted: bool
    data: dict[str, Any] | None


class PullResponse(BaseModel):
    changes: list[Change]
    next_cursor: int
    has_more: bool
    server_revision: int
