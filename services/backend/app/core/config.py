"""Environment-based application settings.

All configuration comes from environment variables (optionally a local `.env`
file). Secrets are typed as ``SecretStr`` so they are masked in ``repr`` and
never accidentally logged or serialized.
"""

from __future__ import annotations

from enum import StrEnum
from functools import lru_cache
from typing import Annotated

from fastapi import Request
from pydantic import Field, SecretStr, field_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict


class Environment(StrEnum):
    DEVELOPMENT = "development"
    TEST = "test"
    STAGING = "staging"
    PRODUCTION = "production"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    app_env: Environment = Environment.DEVELOPMENT
    app_name: str = "LifePilot AI"
    app_version: str = "0.1.0"

    log_level: str = "INFO"
    log_json: bool = False

    database_url: SecretStr = SecretStr(
        "postgresql+asyncpg://lifepilot:lifepilot@127.0.0.1:5432/lifepilot"
    )
    redis_url: SecretStr = SecretStr("redis://127.0.0.1:6379/0")

    readiness_timeout_seconds: float = Field(default=2.0, gt=0, le=10)

    cors_origins: Annotated[list[str], NoDecode] = Field(default_factory=list)

    @field_validator("log_level")
    @classmethod
    def _normalize_log_level(cls, value: str) -> str:
        level = value.upper()
        if level not in {"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"}:
            raise ValueError(f"invalid log level: {value}")
        return level

    @field_validator("cors_origins", mode="before")
    @classmethod
    def _split_origins(cls, value: object) -> object:
        if isinstance(value, str):
            return [origin.strip() for origin in value.split(",") if origin.strip()]
        return value

    @property
    def is_production(self) -> bool:
        return self.app_env == Environment.PRODUCTION

    @property
    def api_docs_enabled(self) -> bool:
        """Interactive API docs are disabled in production to reduce exposure."""
        return not self.is_production


@lru_cache
def get_settings() -> Settings:
    return Settings()


def get_app_settings(request: Request) -> Settings:
    """FastAPI dependency: the settings the running app was created with."""
    settings: Settings = request.app.state.settings
    return settings
