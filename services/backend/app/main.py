"""FastAPI application factory."""

from __future__ import annotations

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api import health
from app.api import v1 as api_v1
from app.core.config import Settings, get_settings
from app.core.errors import ErrorResponse, register_exception_handlers
from app.core.logging import configure_logging, get_logger
from app.core.rate_limit import InMemoryRateLimiter, RedisRateLimiter
from app.core.request_context import RequestContextMiddleware
from app.core.security import AccessTokenService
from app.infrastructure.cache import create_redis, ping_redis
from app.infrastructure.database import create_engine, create_session_factory, ping_database
from app.infrastructure.email import create_email_service
from app.modules.identity.external import build_identity_providers
from app.modules.identity.telegram import build_telegram_auth
from app.modules.intelligence.providers.factory import build_ai_provider

logger = get_logger(__name__)


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    configure_logging(settings.log_level, json_logs=settings.log_json)

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        # Fail fast on missing/weak secrets; messages name settings, never values.
        problems = settings.security_config_errors()
        if problems:
            raise RuntimeError("invalid security configuration: " + "; ".join(problems))
        timeout = settings.readiness_timeout_seconds
        engine = create_engine(settings.database_url.get_secret_value(), connect_timeout=timeout)
        redis = create_redis(settings.redis_url.get_secret_value(), timeout=timeout)

        app.state.db_engine = engine
        app.state.db_session_factory = create_session_factory(engine)
        app.state.redis = redis
        app.state.readiness_timeout = timeout
        # Tests may pre-populate this to substitute fakes.
        if not getattr(app.state, "readiness_checks", None):
            app.state.readiness_checks = {
                "database": lambda: ping_database(engine),
                "redis": lambda: ping_redis(redis),
            }
        app.state.token_service = AccessTokenService(settings)
        app.state.rate_limiter = (
            RedisRateLimiter(redis)
            if settings.rate_limit_backend == "redis"
            else InMemoryRateLimiter()
        )
        # Tests may pre-populate these with fakes (capture outbox, local-key providers).
        if getattr(app.state, "email_service", None) is None:
            app.state.email_service = create_email_service(settings)
        if getattr(app.state, "identity_providers", None) is None:
            app.state.identity_providers = build_identity_providers(settings)
        if getattr(app.state, "telegram_auth", None) is None:
            app.state.telegram_auth = build_telegram_auth(settings)
        # AI: None unless configured (tests may pre-populate a fake provider).
        if getattr(app.state, "ai_provider", None) is None:
            app.state.ai_provider = build_ai_provider(settings)
        app.state.ai_inflight = set()

        logger.info("startup", env=settings.app_env.value, version=settings.app_version)
        try:
            yield
        finally:
            await redis.aclose()
            await engine.dispose()
            logger.info("shutdown")

    app = FastAPI(
        title=settings.app_name,
        version=settings.app_version,
        lifespan=lifespan,
        docs_url="/docs" if settings.api_docs_enabled else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.api_docs_enabled else None,
        responses={500: {"model": ErrorResponse}},
    )

    if settings.cors_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=settings.cors_origins,
            allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
            allow_headers=["Authorization", "Content-Type", "X-Request-ID"],
            allow_credentials=False,
        )
    app.add_middleware(RequestContextMiddleware)

    app.state.settings = settings
    register_exception_handlers(app)
    app.include_router(health.router)
    app.include_router(api_v1.router)
    return app


app = create_app()
