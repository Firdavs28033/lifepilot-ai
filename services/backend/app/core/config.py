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
        # `KEY=` (as .env.example and docker-compose pass for unset values) means "not set",
        # never an empty secret or an unparsable number.
        env_ignore_empty=True,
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

    # ---- Identity & security (Phase 04) ---------------------------------
    # "kid1:secret1,kid2:secret2"; every secret >= 32 bytes. New tokens use the active kid.
    jwt_signing_keys: SecretStr | None = None
    jwt_active_kid: str | None = None
    jwt_issuer: str = "lifepilot-api"
    jwt_audience: str = "lifepilot-mobile"
    access_token_ttl_seconds: int = Field(default=900, ge=60, le=3600)
    refresh_session_ttl_days: int = Field(default=30, ge=1, le=180)
    refresh_reuse_grace_seconds: int = Field(default=20, ge=0, le=120)
    # Key for HMAC-hashing refresh tokens and one-time codes (>= 32 bytes).
    token_hash_key: SecretStr | None = None
    one_time_code_ttl_minutes: int = Field(default=30, ge=5, le=120)
    one_time_code_max_attempts: int = Field(default=5, ge=1, le=10)
    recent_auth_window_seconds: int = Field(default=300, ge=60, le=3600)

    # Email: "capture" (dev/test only), "smtp", or "disabled".
    email_transport: str = "capture"
    email_from: str = "LifePilot AI <no-reply@lifepilot.local>"
    email_capture_dir: str | None = None
    smtp_host: str | None = None
    smtp_port: int = 587
    smtp_username: str | None = None
    smtp_password: SecretStr | None = None
    smtp_use_tls: bool = False  # implicit TLS (port 465)
    smtp_use_starttls: bool = True

    # Rate limiting: "redis" (deployments) or "memory" (tests / single process).
    rate_limit_backend: str = "redis"
    # Proxies whose X-Forwarded-For is trusted (exact IPs). Empty = trust no header.
    trusted_proxies: Annotated[list[str], NoDecode] = Field(default_factory=list)

    # External identity (configuration-blocked until set). Comma-separated client IDs.
    google_client_ids: Annotated[list[str], NoDecode] = Field(default_factory=list)
    apple_client_ids: Annotated[list[str], NoDecode] = Field(default_factory=list)

    # Telegram sign-in (Prompt 006.2; docs/TELEGRAM_AUTH_SETUP.md). Configuration-blocked until
    # enabled with BotFather credentials and a public HTTPS callback.
    telegram_auth_enabled: bool = False
    telegram_client_id: str | None = None  # the bot id shown under BotFather → Login Widget
    telegram_client_secret: SecretStr | None = None
    # Public URL of GET /api/v1/auth/telegram/callback, registered as an Allowed URL.
    telegram_redirect_uri: str | None = None
    telegram_oidc_issuer: str = "https://oauth.telegram.org"
    # Where the callback sends the browser back to the app (custom scheme or App Link).
    telegram_app_redirect_uri: str = "lifepilot://auth/telegram"

    # ---- AI (Phase 06; docs/AI_PROVIDER_SETUP.md) ----------------------------------------
    # Off by default. "anthropic" is the implemented real provider; "fake" is for automated
    # tests only and is refused in production. No model id is hardcoded: set AI_MODEL.
    ai_enabled: bool = False
    ai_provider: str = "anthropic"
    ai_model: str | None = None
    # Optional cheaper model for short, routine requests (briefings, chat). Unset = AI_MODEL.
    ai_light_model: str | None = None
    ai_api_key: SecretStr | None = None
    ai_request_timeout_seconds: float = Field(default=45.0, gt=0, le=300)
    ai_max_retries: int = Field(default=1, ge=0, le=3)
    ai_max_input_tokens: int = Field(default=24_000, ge=1_000, le=400_000)
    ai_max_output_tokens: int = Field(default=2_000, ge=200, le=32_000)
    # Server-side refusal fallback within the same provider (Anthropic "fallbacks").
    ai_provider_fallbacks: bool = True
    # Quotas and spending (all users of this deployment).
    ai_daily_user_request_limit: int = Field(default=40, ge=0)
    ai_monthly_user_request_limit: int = Field(default=600, ge=0)
    ai_global_daily_budget_usd: float = Field(default=5.0, ge=0)
    # Pricing metadata for cost estimates (USD per 1M tokens). Unset = cost unknown.
    ai_price_input_per_mtok: float | None = Field(default=None, ge=0)
    ai_price_output_per_mtok: float | None = Field(default=None, ge=0)

    @field_validator("ai_provider")
    @classmethod
    def _check_ai_provider(cls, value: str) -> str:
        value = value.strip().lower()
        if value not in {"anthropic", "fake"}:
            raise ValueError("AI_PROVIDER must be anthropic or fake")
        return value

    @field_validator("log_level")
    @classmethod
    def _normalize_log_level(cls, value: str) -> str:
        level = value.upper()
        if level not in {"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"}:
            raise ValueError(f"invalid log level: {value}")
        return level

    @field_validator(
        "cors_origins", "trusted_proxies", "google_client_ids", "apple_client_ids", mode="before"
    )
    @classmethod
    def _split_origins(cls, value: object) -> object:
        if isinstance(value, str):
            return [origin.strip() for origin in value.split(",") if origin.strip()]
        return value

    @field_validator("email_transport")
    @classmethod
    def _check_email_transport(cls, value: str) -> str:
        if value not in {"capture", "smtp", "disabled"}:
            raise ValueError("email_transport must be capture, smtp or disabled")
        return value

    @field_validator("rate_limit_backend")
    @classmethod
    def _check_rate_limit_backend(cls, value: str) -> str:
        if value not in {"redis", "memory"}:
            raise ValueError("rate_limit_backend must be redis or memory")
        return value

    def signing_keys(self) -> dict[str, bytes]:
        """Parsed JWT signing keys ({kid: secret})."""
        if self.jwt_signing_keys is None:
            return {}
        keys: dict[str, bytes] = {}
        for item in self.jwt_signing_keys.get_secret_value().split(","):
            if not item.strip():
                continue
            kid, sep, secret = item.strip().partition(":")
            if not sep:
                raise ValueError("JWT_SIGNING_KEYS entries must be 'kid:secret'")
            keys[kid.strip()] = secret.strip().encode()
        return keys

    def security_config_errors(self) -> list[str]:
        """Problems that must stop the app from starting (checked in the lifespan)."""
        errors: list[str] = []
        try:
            keys = self.signing_keys()
        except ValueError as exc:
            return [str(exc)]
        if not keys:
            errors.append("JWT_SIGNING_KEYS is required")
        elif any(len(secret) < 32 for secret in keys.values()):
            errors.append("every JWT signing secret must be at least 32 bytes")
        if not self.jwt_active_kid or self.jwt_active_kid not in keys:
            errors.append("JWT_ACTIVE_KID must name one of JWT_SIGNING_KEYS")
        if self.token_hash_key is None or len(self.token_hash_key.get_secret_value()) < 32:
            errors.append("TOKEN_HASH_KEY (>= 32 bytes) is required")
        if self.is_production:
            if self.email_transport == "capture":
                errors.append("EMAIL_TRANSPORT=capture is not allowed in production")
            if self.rate_limit_backend != "redis":
                errors.append("RATE_LIMIT_BACKEND must be redis in production")
        if self.email_transport == "smtp" and not self.smtp_host:
            errors.append("SMTP_HOST is required when EMAIL_TRANSPORT=smtp")
        errors.extend(self._telegram_config_errors())
        if self.is_production and self.ai_provider == "fake":
            errors.append("AI_PROVIDER=fake is not allowed in production")
        if self.ai_enabled and self.ai_provider == "anthropic":
            if self.ai_api_key is None or not self.ai_model:
                errors.append("AI_ENABLED with AI_PROVIDER=anthropic needs AI_API_KEY and AI_MODEL")
            # Without prices every cost estimate is unknown and the daily budget never trips.
            if self.is_production and (
                self.ai_price_input_per_mtok is None or self.ai_price_output_per_mtok is None
            ):
                errors.append(
                    "AI_PRICE_INPUT_PER_MTOK and AI_PRICE_OUTPUT_PER_MTOK are required in "
                    "production so AI_GLOBAL_DAILY_BUDGET_USD can be enforced"
                )
        return errors

    def _telegram_config_errors(self) -> list[str]:
        if not self.telegram_auth_enabled:
            return []
        errors: list[str] = []
        if not self.telegram_client_id or self.telegram_client_secret is None:
            errors.append(
                "TELEGRAM_AUTH_ENABLED needs TELEGRAM_CLIENT_ID and TELEGRAM_CLIENT_SECRET"
            )
        if not self.telegram_redirect_uri:
            errors.append("TELEGRAM_AUTH_ENABLED needs TELEGRAM_REDIRECT_URI")
        elif not self.telegram_redirect_uri.startswith("https://") and self.is_production:
            errors.append("TELEGRAM_REDIRECT_URI must use https in production")
        if not self.telegram_oidc_issuer.startswith("https://"):
            errors.append("TELEGRAM_OIDC_ISSUER must use https")
        scheme, sep, _ = self.telegram_app_redirect_uri.partition("://")
        if not sep or not scheme or scheme in {"http", "javascript", "data", "file"}:
            errors.append("TELEGRAM_APP_REDIRECT_URI must be https:// or an app scheme")
        return errors

    @property
    def telegram_configured(self) -> bool:
        """True when Telegram sign-in can actually start (all settings present)."""
        return self.telegram_auth_enabled and not self._telegram_config_errors()

    @property
    def ai_configured(self) -> bool:
        """True when AI requests can actually be served."""
        if not self.ai_enabled:
            return False
        if self.ai_provider == "fake":
            return not self.is_production
        return self.ai_api_key is not None and bool(self.ai_model)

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
