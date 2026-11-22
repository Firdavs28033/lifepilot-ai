"""Shared API dependencies: database session, identity service, authenticated principal."""

from __future__ import annotations

from typing import Annotated

from fastapi import Depends, Request, Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings, get_app_settings
from app.core.rate_limit import LIMITS, RateLimiter, client_ip, enforce
from app.core.security import AccessTokenError, AccessTokenService
from app.infrastructure.database import get_db_session, utcnow
from app.modules.identity import errors
from app.modules.identity.models import AuthSession, User
from app.modules.identity.service import IdentityService, Principal

DbSession = Annotated[AsyncSession, Depends(get_db_session)]
AppSettings = Annotated[Settings, Depends(get_app_settings)]


def get_identity_service(request: Request, db: DbSession, settings: AppSettings) -> IdentityService:
    state = request.app.state
    return IdentityService(
        db,
        settings,
        state.token_service,
        state.email_service,
        state.identity_providers,
        state.telegram_auth,
    )


Identity = Annotated[IdentityService, Depends(get_identity_service)]


def no_store(response: Response) -> None:
    """Responses carrying tokens or personal data must not be cached."""
    response.headers["Cache-Control"] = "no-store"
    response.headers["Pragma"] = "no-cache"


class RateLimit:
    """``await limit("login_ip", subject)``; subjects are hashed by the limiter."""

    def __init__(self, limiter: RateLimiter, ip: str) -> None:
        self._limiter = limiter
        self.ip = ip

    async def __call__(self, limit_name: str, subject: str) -> None:
        await enforce(self._limiter, LIMITS[limit_name], subject)


def get_rate_limit(request: Request, settings: AppSettings) -> RateLimit:
    return RateLimit(request.app.state.rate_limiter, client_ip(request, settings.trusted_proxies))


Limits = Annotated[RateLimit, Depends(get_rate_limit)]


def _bearer_token(request: Request) -> str:
    header = request.headers.get("authorization", "")
    scheme, _, token = header.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        raise errors.NotAuthenticatedError
    return token.strip()


async def current_principal(request: Request, db: DbSession) -> Principal:
    """Token → session → user. Revocation and account status apply immediately."""
    token_service: AccessTokenService = request.app.state.token_service
    try:
        claims = token_service.verify(_bearer_token(request))
    except AccessTokenError as exc:
        if exc.reason == "expired":
            raise errors.TokenExpiredError from exc
        raise errors.InvalidTokenError from exc
    session = await db.get(AuthSession, claims.session_id)
    if (
        session is None
        or session.user_id != claims.user_id
        or session.revoked_at is not None
        or session.expires_at <= utcnow()
    ):
        raise errors.SessionRevokedError
    user = await db.get(User, claims.user_id)
    if user is None:
        raise errors.SessionRevokedError
    if user.account_status != "active":
        raise errors.AccountDisabledError
    return Principal(user=user, session=session)


CurrentPrincipal = Annotated[Principal, Depends(current_principal)]
