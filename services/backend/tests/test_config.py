from __future__ import annotations

import pytest
from pydantic import ValidationError

from app.core.config import Environment, Settings
from tests.conftest import make_settings


def test_secrets_are_masked_in_repr() -> None:
    settings = make_settings()
    text = repr(settings) + str(settings.model_dump())
    assert "u:p@" not in text
    assert "**********" in text


def test_cors_origins_parsed_from_comma_separated_env(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("CORS_ORIGINS", "http://localhost:3000, http://127.0.0.1:3000 ,")
    settings = Settings(_env_file=None)  # type: ignore[call-arg]
    assert settings.cors_origins == ["http://localhost:3000", "http://127.0.0.1:3000"]


def test_settings_read_from_environment(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("LOG_LEVEL", "warning")
    settings = Settings(_env_file=None)  # type: ignore[call-arg]
    assert settings.app_env is Environment.PRODUCTION
    assert settings.log_level == "WARNING"
    assert settings.is_production
    assert not settings.api_docs_enabled


def test_empty_env_values_mean_unset(monkeypatch: pytest.MonkeyPatch) -> None:
    # docker-compose passes `KEY=` for unset optional values.
    for key in ("AI_API_KEY", "AI_MODEL", "AI_PRICE_INPUT_PER_MTOK", "AI_PRICE_OUTPUT_PER_MTOK"):
        monkeypatch.setenv(key, "")
    monkeypatch.setenv("AI_ENABLED", "true")
    settings = Settings(_env_file=None)  # type: ignore[call-arg]
    assert settings.ai_api_key is None
    assert settings.ai_price_input_per_mtok is None
    assert settings.ai_configured is False


def test_invalid_log_level_rejected() -> None:
    with pytest.raises(ValidationError):
        make_settings(log_level="LOUD")


def test_readiness_timeout_must_be_bounded() -> None:
    with pytest.raises(ValidationError):
        make_settings(readiness_timeout_seconds=0)
    with pytest.raises(ValidationError):
        make_settings(readiness_timeout_seconds=60)
