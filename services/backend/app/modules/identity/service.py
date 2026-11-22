"""Identity business rules (docs/AUTHENTICATION.md).

The service owns transactions: each public method commits exactly what it changed. It never
logs or stores passwords, refresh tokens or codes in clear.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import secrets
import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any
from urllib.parse import urlencode

from sqlalchemy import delete, func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.errors import NotFoundError
from app.core.logging import get_logger
from app.core.security import (
    AccessTokenService,
    burn_password_verification,
    constant_time_equals,
    hash_password,
    keyed_hash,
    new_one_time_code,
    new_refresh_token,
    normalize_code,
    password_needs_rehash,
    verify_password,
)
from app.infrastructure.database import utcnow
from app.infrastructure.email import (
    EmailService,
    existing_account_email,
    password_reset_email,
    verification_email,
)
from app.modules.identity import errors
from app.modules.identity.external import ExternalTokenError, IdentityProvider
from app.modules.identity.models import (
    AuthSession,
    EmailVerificationToken,
    ExternalAuthTransaction,
    ExternalIdentity,
    PasswordResetToken,
    RefreshTokenHistory,
    SecurityAuditEvent,
    User,
    UserProfile,
)
from app.modules.identity.schemas import (
    BrowserAuthStartResponse,
    ProvidersResponse,
    SessionResponse,
    TokenResponse,
    UserResponse,
    normalize_email,
)
from app.modules.identity.telegram import (
    TelegramAuth,
    TelegramUnavailableError,
    s256,
)
from app.modules.intelligence.service import IntelligenceService
from app.modules.sync.service import SyncService

logger = get_logger(__name__)

EXPORT_FORMAT = "lifepilot.account-export.v3"

CodeModel = type[EmailVerificationToken] | type[PasswordResetToken]

# Browser-based provider sign-in (docs/TELEGRAM_AUTH_SETUP.md).
AUTH_TRANSACTION_TTL = timedelta(minutes=10)
HANDOFF_TTL = timedelta(minutes=2)


@dataclass(frozen=True)
class Principal:
    """The authenticated caller, resolved from a verified access token."""

    user: User
    session: AuthSession


class IdentityService:
    def __init__(
        self,
        db: AsyncSession,
        settings: Settings,
        tokens: AccessTokenService,
        email: EmailService,
        providers: dict[str, IdentityProvider],
        telegram: TelegramAuth | None = None,
    ) -> None:
        self._db = db
        self._settings = settings
        self._tokens = tokens
        self._email = email
        self._providers = providers
        self._telegram_auth = telegram
        self._hash_key = (
            settings.token_hash_key.get_secret_value().encode() if settings.token_hash_key else b""
        )

    # ---- helpers ------------------------------------------------------------------

    def _hash(self, value: str) -> str:
        return keyed_hash(self._hash_key, value)

    def _audit(
        self,
        event_type: str,
        user_id: uuid.UUID | None,
        session_id: uuid.UUID | None = None,
        **details: str,
    ) -> None:
        """Audit events hold ids, a type and non-secret details only."""
        self._db.add(
            SecurityAuditEvent(
                user_id=user_id,
                session_id=session_id,
                event_type=event_type,
                details=details or None,
            )
        )
        logger.info("security_event", event_type=event_type)

    async def _user_by_email(self, email: str) -> User | None:
        result = await self._db.execute(
            select(User).where(User.normalized_email == normalize_email(email))
        )
        return result.scalar_one_or_none()

    async def _profile(self, user: User) -> UserProfile:
        profile = await self._db.get(UserProfile, user.id)
        if profile is None:
            profile = UserProfile(user_id=user.id)
            self._db.add(profile)
        return profile

    async def user_response(self, user: User) -> UserResponse:
        profile = await self._db.get(UserProfile, user.id)
        providers = (
            await self._db.execute(
                select(ExternalIdentity.provider)
                .where(ExternalIdentity.user_id == user.id)
                .order_by(ExternalIdentity.provider)
            )
        ).scalars()
        return UserResponse(
            id=user.id,
            email=user.email,
            email_verified=user.email_verified_at is not None,
            display_name=profile.display_name if profile else None,
            preferred_language=profile.preferred_language if profile else None,
            timezone=profile.timezone if profile else None,
            pending_email=user.pending_email,
            has_password=user.password_hash is not None,
            linked_providers=list(providers),
            created_at=user.created_at,
        )

    async def _issue_code(self, model: CodeModel, user: User) -> str:
        now = utcnow()
        # Only the newest code is valid.
        await self._db.execute(
            update(model)
            .where(model.user_id == user.id, model.used_at.is_(None))
            .values(used_at=now)
        )
        code = new_one_time_code()
        self._db.add(
            model(
                user_id=user.id,
                code_hash=self._hash(code),
                expires_at=now + timedelta(minutes=self._settings.one_time_code_ttl_minutes),
            )
        )
        return code

    async def _consume_code(self, model: CodeModel, user: User, code: str) -> bool:
        """Checks the newest unused code; wrong guesses are counted and committed."""
        now = utcnow()
        token = (
            await self._db.execute(
                select(model)
                .where(model.user_id == user.id, model.used_at.is_(None))
                .order_by(model.created_at.desc())
                .limit(1)
                .with_for_update()
            )
        ).scalar_one_or_none()
        if (
            token is None
            or token.expires_at <= now
            or token.attempts >= self._settings.one_time_code_max_attempts
        ):
            return False
        if not constant_time_equals(token.code_hash, self._hash(normalize_code(code))):
            token.attempts += 1
            await self._db.commit()
            return False
        token.used_at = now
        return True

    async def _new_session(self, user: User, device_label: str | None) -> TokenResponse:
        now = utcnow()
        refresh_token = new_refresh_token()
        session = AuthSession(
            user_id=user.id,
            refresh_token_hash=self._hash(refresh_token),
            device_label=device_label,
            created_at=now,
            last_used_at=now,
            expires_at=now + timedelta(days=self._settings.refresh_session_ttl_days),
        )
        self._db.add(session)
        await self._db.flush()
        return await self._token_response(user, session, refresh_token)

    async def _token_response(
        self, user: User, session: AuthSession, refresh_token: str
    ) -> TokenResponse:
        access = self._tokens.issue(user.id, session.id)
        return TokenResponse(
            access_token=access.token,
            expires_in=self._settings.access_token_ttl_seconds,
            refresh_token=refresh_token,
            refresh_expires_at=session.expires_at,
            session_id=session.id,
            user=await self.user_response(user),
        )

    async def _revoke_sessions(
        self, user_id: uuid.UUID, reason: str, *, except_session: uuid.UUID | None = None
    ) -> None:
        stmt = (
            update(AuthSession)
            .where(AuthSession.user_id == user_id, AuthSession.revoked_at.is_(None))
            .values(revoked_at=utcnow(), revoke_reason=reason)
        )
        if except_session is not None:
            stmt = stmt.where(AuthSession.id != except_session)
        await self._db.execute(stmt)

    # ---- registration and verification -------------------------------------------

    async def register(
        self,
        email: str,
        password: str,
        display_name: str | None,
        preferred_language: str | None,
    ) -> None:
        """Same outcome and similar cost whether or not the email is registered."""
        password_hash = hash_password(password)
        existing = await self._user_by_email(email)
        if existing is not None:
            await self._email.send(existing_account_email(existing.email))
            return
        user = User(email=email.strip(), normalized_email=normalize_email(email))
        user.password_hash = password_hash
        self._db.add(user)
        try:
            await self._db.flush()
        except IntegrityError:  # concurrent registration of the same email
            await self._db.rollback()
            return
        self._db.add(
            UserProfile(
                user_id=user.id,
                display_name=display_name,
                preferred_language=preferred_language,
            )
        )
        code = await self._issue_code(EmailVerificationToken, user)
        self._audit("account_created", user.id, method="password")
        await self._db.commit()
        await self._email.send(
            verification_email(user.email, code, self._settings.one_time_code_ttl_minutes)
        )

    async def resend_verification(self, email: str) -> None:
        user = await self._user_by_email(email)
        if user is None or user.email_verified_at is not None or user.account_status != "active":
            return
        code = await self._issue_code(EmailVerificationToken, user)
        await self._db.commit()
        await self._email.send(
            verification_email(user.email, code, self._settings.one_time_code_ttl_minutes)
        )

    async def verify_email(self, email: str, code: str) -> None:
        user = await self._user_by_email(email)
        if user is None or user.email_verified_at is not None:
            raise errors.InvalidCodeError
        if not await self._consume_code(EmailVerificationToken, user, code):
            raise errors.InvalidCodeError
        user.email_verified_at = utcnow()
        self._audit("email_verified", user.id)
        await self._db.commit()

    # ---- sign in / tokens ------------------------------------------------------------

    async def login(self, email: str, password: str, device_label: str | None) -> TokenResponse:
        user = await self._user_by_email(email)
        if user is None or user.password_hash is None:
            burn_password_verification(password)
            raise errors.InvalidCredentialsError
        if not verify_password(user.password_hash, password):
            self._audit("login_failed", user.id)
            await self._db.commit()
            raise errors.InvalidCredentialsError
        if user.account_status != "active":
            raise errors.AccountDisabledError
        if password_needs_rehash(user.password_hash):
            user.password_hash = hash_password(password)
        response = await self._new_session(user, device_label)
        self._audit("login_succeeded", user.id, response.session_id, method="password")
        await self._db.commit()
        return response

    async def refresh(self, refresh_token: str) -> TokenResponse:
        token_hash = self._hash(refresh_token)
        now = utcnow()
        session = (
            await self._db.execute(
                select(AuthSession)
                .where(AuthSession.refresh_token_hash == token_hash)
                .with_for_update()
            )
        ).scalar_one_or_none()
        if session is None:
            await self._handle_unknown_refresh(token_hash, now)
            raise errors.InvalidRefreshTokenError
        if session.revoked_at is not None or session.expires_at <= now:
            raise errors.InvalidRefreshTokenError
        user = await self._db.get(User, session.user_id)
        if user is None or user.account_status != "active":
            raise errors.InvalidRefreshTokenError
        new_token = new_refresh_token()
        self._db.add(
            RefreshTokenHistory(session_id=session.id, token_hash=token_hash, rotated_at=now)
        )
        session.refresh_token_hash = self._hash(new_token)
        session.last_used_at = now
        response = await self._token_response(user, session, new_token)
        await self._db.commit()
        return response

    async def _handle_unknown_refresh(self, token_hash: str, now: datetime) -> None:
        """A rotated token: within the grace window it is a race, after it a replay."""
        history = (
            await self._db.execute(
                select(RefreshTokenHistory).where(RefreshTokenHistory.token_hash == token_hash)
            )
        ).scalar_one_or_none()
        if history is None:
            return
        session = (
            await self._db.execute(
                select(AuthSession).where(AuthSession.id == history.session_id).with_for_update()
            )
        ).scalar_one_or_none()
        if session is None or session.revoked_at is not None:
            return
        grace = timedelta(seconds=self._settings.refresh_reuse_grace_seconds)
        if now - history.rotated_at <= grace:
            raise errors.RefreshConflictError
        session.revoked_at = now
        session.revoke_reason = "refresh_reuse"
        self._audit("refresh_token_reuse_detected", session.user_id, session.id)
        await self._db.commit()
        raise errors.RefreshTokenReusedError

    async def logout(self, principal: Principal) -> None:
        principal.session.revoked_at = utcnow()
        principal.session.revoke_reason = "logout"
        self._audit("logout", principal.user.id, principal.session.id)
        await self._db.commit()

    async def logout_all(self, principal: Principal) -> None:
        await self._revoke_sessions(principal.user.id, "logout_all")
        self._audit("logout_all", principal.user.id, principal.session.id)
        await self._db.commit()

    # ---- passwords ------------------------------------------------------------------

    async def forgot_password(self, email: str) -> None:
        user = await self._user_by_email(email)
        if user is None or user.account_status != "active":
            return
        code = await self._issue_code(PasswordResetToken, user)
        self._audit("password_reset_requested", user.id)
        await self._db.commit()
        await self._email.send(
            password_reset_email(user.email, code, self._settings.one_time_code_ttl_minutes)
        )

    async def reset_password(self, email: str, code: str, new_password: str) -> None:
        user = await self._user_by_email(email)
        if user is None or user.account_status != "active":
            raise errors.InvalidCodeError
        if not await self._consume_code(PasswordResetToken, user, code):
            raise errors.InvalidCodeError
        user.password_hash = hash_password(new_password)
        if user.email_verified_at is None:  # the code proves control of the mailbox
            user.email_verified_at = utcnow()
        await self._revoke_sessions(user.id, "password_reset")
        self._audit("password_reset_completed", user.id)
        await self._db.commit()

    async def change_password(
        self, principal: Principal, current_password: str, new_password: str
    ) -> None:
        user = principal.user
        if user.password_hash is None or not verify_password(user.password_hash, current_password):
            self._audit("password_change_failed", user.id, principal.session.id)
            await self._db.commit()
            raise errors.InvalidPasswordError
        user.password_hash = hash_password(new_password)
        await self._revoke_sessions(
            user.id, "password_changed", except_session=principal.session.id
        )
        self._audit("password_changed", user.id, principal.session.id)
        await self._db.commit()

    # ---- sessions -------------------------------------------------------------------

    async def list_sessions(self, principal: Principal) -> list[SessionResponse]:
        rows = (
            await self._db.execute(
                select(AuthSession)
                .where(
                    AuthSession.user_id == principal.user.id,
                    AuthSession.revoked_at.is_(None),
                    AuthSession.expires_at > utcnow(),
                )
                .order_by(AuthSession.last_used_at.desc())
            )
        ).scalars()
        return [
            SessionResponse(
                id=s.id,
                device_label=s.device_label,
                created_at=s.created_at,
                last_used_at=s.last_used_at,
                expires_at=s.expires_at,
                current=s.id == principal.session.id,
            )
            for s in rows
        ]

    async def revoke_session(self, principal: Principal, session_id: uuid.UUID) -> None:
        session = (
            await self._db.execute(
                select(AuthSession).where(
                    AuthSession.id == session_id,
                    AuthSession.user_id == principal.user.id,  # never another user's session
                    AuthSession.revoked_at.is_(None),
                )
            )
        ).scalar_one_or_none()
        if session is None:
            raise NotFoundError
        session.revoked_at = utcnow()
        session.revoke_reason = "revoked_by_user"
        self._audit("session_revoked", principal.user.id, session.id)
        await self._db.commit()

    # ---- profile, export, deletion ------------------------------------------------

    async def update_me(self, principal: Principal, changes: dict[str, Any]) -> UserResponse:
        profile = await self._profile(principal.user)
        for field in ("display_name", "preferred_language", "timezone"):
            if field in changes:
                setattr(profile, field, changes[field])
        profile.updated_at = utcnow()
        await self._db.commit()
        return await self.user_response(principal.user)

    async def export(self, principal: Principal) -> dict[str, Any]:
        user = principal.user
        sessions = (
            await self._db.execute(
                select(AuthSession)
                .where(AuthSession.user_id == user.id)
                .order_by(AuthSession.created_at)
            )
        ).scalars()
        identities = (
            await self._db.execute(
                select(ExternalIdentity).where(ExternalIdentity.user_id == user.id)
            )
        ).scalars()
        events = (
            await self._db.execute(
                select(SecurityAuditEvent)
                .where(SecurityAuditEvent.user_id == user.id)
                .order_by(SecurityAuditEvent.created_at)
            )
        ).scalars()
        me = await self.user_response(user)
        return {
            "format": EXPORT_FORMAT,
            "exported_at": utcnow().isoformat(),
            "account": {
                "id": str(user.id),
                "email": user.email,
                "email_verified": me.email_verified,
                "pending_email": user.pending_email,
                "account_status": user.account_status,
                "has_password": me.has_password,
                "created_at": user.created_at.isoformat(),
            },
            "profile": {
                "display_name": me.display_name,
                "preferred_language": me.preferred_language,
                "timezone": me.timezone,
            },
            "sessions": [
                {
                    "id": str(s.id),
                    "device_label": s.device_label,
                    "created_at": s.created_at.isoformat(),
                    "last_used_at": s.last_used_at.isoformat(),
                    "expires_at": s.expires_at.isoformat(),
                    "revoked_at": s.revoked_at.isoformat() if s.revoked_at else None,
                }
                for s in sessions
            ],
            "linked_providers": [
                {"provider": i.provider, "linked_at": i.created_at.isoformat()} for i in identities
            ],
            "security_events": [
                {"type": e.event_type, "at": e.created_at.isoformat()} for e in events
            ],
            # Synchronized life data (Phase 05). Data that was never synced stays only on
            # the device that created it.
            "life_data": await SyncService(self._db, user.id).export(),
            # AI data (Phase 06): conversations, memories, reviews, proposals, preferences.
            "ai": await IntelligenceService(
                self._db, self._settings, user.id, None, set()
            ).export(),
            "local_data_note": (
                "Only synchronized tasks, goals, milestones, habits and habit records are "
                "included. Data kept only on a device (guest mode or not yet synced) is not."
            ),
        }

    async def _require_recent_auth(
        self, principal: Principal, password: str | None, failed_event: str
    ) -> None:
        """The password when the account has one; otherwise a session started recently."""
        user = principal.user
        if user.password_hash is not None:
            if password is None or not verify_password(user.password_hash, password):
                self._audit(failed_event, user.id, principal.session.id)
                await self._db.commit()
                raise errors.InvalidPasswordError
        else:
            window = timedelta(seconds=self._settings.recent_auth_window_seconds)
            if utcnow() - principal.session.created_at > window:
                raise errors.ReauthenticationRequiredError

    async def delete_account(self, principal: Principal, password: str | None) -> None:
        user = principal.user
        await self._require_recent_auth(principal, password, "account_delete_failed")
        user_id = user.id
        # Cascades remove profile, sessions, token history, codes and external identities;
        # audit events keep their row with user_id set to NULL (anonymised).
        await self._db.execute(delete(User).where(User.id == user_id))
        self._audit("account_deleted", None)
        await self._db.commit()
        self._db.expunge_all()

    # ---- external identity ----------------------------------------------------------

    async def external_login(
        self, provider_name: str, id_token: str, nonce: str, device_label: str | None
    ) -> TokenResponse:
        provider = self._providers.get(provider_name)
        if provider is None:
            raise errors.ProviderNotConfiguredError
        try:
            claims = await provider.verify(id_token, nonce)
        except ExternalTokenError as exc:
            raise errors.InvalidExternalTokenError from exc
        identity = (
            await self._db.execute(
                select(ExternalIdentity).where(
                    ExternalIdentity.provider == provider_name,
                    ExternalIdentity.provider_subject == claims.subject,
                )
            )
        ).scalar_one_or_none()
        if identity is not None:
            user = await self._db.get(User, identity.user_id)
            if user is None:
                raise errors.InvalidExternalTokenError
            if user.account_status != "active":
                raise errors.AccountDisabledError
        else:
            if not claims.email or not claims.email_verified:
                raise errors.ExternalEmailRequiredError
            if await self._user_by_email(claims.email) is not None:
                # Never link automatically by email (account-takeover risk).
                raise errors.AccountLinkRequiredError
            user = User(
                email=claims.email,
                normalized_email=normalize_email(claims.email),
                email_verified_at=utcnow(),
            )
            self._db.add(user)
            await self._db.flush()
            self._db.add(UserProfile(user_id=user.id))
            self._db.add(
                ExternalIdentity(
                    user_id=user.id, provider=provider_name, provider_subject=claims.subject
                )
            )
            self._audit("account_created", user.id, method=provider_name)
        response = await self._new_session(user, device_label)
        self._audit("login_succeeded", user.id, response.session_id, method=provider_name)
        await self._db.commit()
        return response

    def providers(self) -> ProvidersResponse:
        return ProvidersResponse(
            google="google" in self._providers,
            apple="apple" in self._providers,
            telegram=self._telegram_auth is not None,
        )

    # ---- identities and email for any account ---------------------------------------

    async def unlink_identity(
        self, principal: Principal, provider: str, password: str | None
    ) -> UserResponse:
        """Never removes the last way to sign in."""
        user = principal.user
        await self._require_recent_auth(principal, password, "identity_unlink_failed")
        identity = await self._identity_of(user.id, provider)
        if identity is None:
            raise NotFoundError
        others = (
            await self._db.execute(
                select(func.count())
                .select_from(ExternalIdentity)
                .where(ExternalIdentity.user_id == user.id, ExternalIdentity.id != identity.id)
            )
        ).scalar_one()
        has_password_login = user.password_hash is not None and user.email is not None
        if not others and not has_password_login:
            raise errors.LastLoginMethodError
        await self._db.delete(identity)
        self._audit("identity_unlinked", user.id, principal.session.id, provider=provider)
        await self._db.commit()
        return await self.user_response(user)

    async def add_email(self, principal: Principal, email: str) -> None:
        """Email-less accounts only. The address stays pending until its code is verified;
        an address that already has an account gets a notice, never a code."""
        user = principal.user
        if user.email is not None:
            raise errors.EmailAlreadySetError
        existing = await self._user_by_email(email)
        if existing is not None and existing.email is not None:
            user.pending_email = None
            await self._db.commit()
            await self._email.send(existing_account_email(existing.email))
            return
        pending = email.strip()
        user.pending_email = pending
        code = await self._issue_code(EmailVerificationToken, user)
        self._audit("email_add_requested", user.id, principal.session.id)
        await self._db.commit()
        await self._email.send(
            verification_email(pending, code, self._settings.one_time_code_ttl_minutes)
        )

    async def confirm_email(self, principal: Principal, code: str) -> UserResponse:
        user = principal.user
        pending = user.pending_email
        if user.email is not None or pending is None:
            raise errors.InvalidCodeError
        if not await self._consume_code(EmailVerificationToken, user, code):
            raise errors.InvalidCodeError
        if await self._user_by_email(pending) is not None:
            user.pending_email = None
            await self._db.commit()
            raise errors.EmailInUseError
        user.email = pending
        user.normalized_email = normalize_email(pending)
        user.email_verified_at = utcnow()
        user.pending_email = None
        try:
            await self._db.flush()
        except IntegrityError as exc:  # registered concurrently
            await self._db.rollback()
            raise errors.EmailInUseError from exc
        self._audit("email_added", user.id, principal.session.id)
        await self._db.commit()
        return await self.user_response(user)

    # ---- Telegram (browser-based OIDC, docs/TELEGRAM_AUTH_SETUP.md) -------------------

    def _telegram(self) -> TelegramAuth:
        if self._telegram_auth is None:
            raise errors.ProviderNotConfiguredError
        return self._telegram_auth

    def _derive(self, transaction_id: uuid.UUID, purpose: str) -> str:
        """PKCE verifier / nonce for Telegram: derived, never stored (43 base64url chars)."""
        mac = hmac.new(
            self._hash_key, f"telegram:{purpose}:{transaction_id}".encode(), hashlib.sha256
        ).digest()
        return base64.urlsafe_b64encode(mac).rstrip(b"=").decode("ascii")

    def _app_redirect(self, **params: str) -> str:
        base = self._settings.telegram_app_redirect_uri
        return f"{base}{'&' if '?' in base else '?'}{urlencode(params)}"

    async def _identity_of(self, user_id: uuid.UUID, provider: str) -> ExternalIdentity | None:
        return (
            await self._db.execute(
                select(ExternalIdentity).where(
                    ExternalIdentity.user_id == user_id, ExternalIdentity.provider == provider
                )
            )
        ).scalar_one_or_none()

    async def _identity_by_subject(self, provider: str, subject: str) -> ExternalIdentity | None:
        return (
            await self._db.execute(
                select(ExternalIdentity).where(
                    ExternalIdentity.provider == provider,
                    ExternalIdentity.provider_subject == subject,
                )
            )
        ).scalar_one_or_none()

    async def telegram_start(
        self,
        code_challenge: str,
        device_label: str | None,
        *,
        purpose: str = "login",
        user_id: uuid.UUID | None = None,
    ) -> BrowserAuthStartResponse:
        telegram = self._telegram()
        now = utcnow()
        await self._db.execute(
            delete(ExternalAuthTransaction).where(ExternalAuthTransaction.expires_at <= now)
        )
        state = secrets.token_urlsafe(32)
        transaction = ExternalAuthTransaction(
            id=uuid.uuid4(),
            provider="telegram",
            purpose=purpose,
            user_id=user_id,
            state_hash=self._hash(state),
            app_challenge=code_challenge,
            status="started",
            device_label=device_label,
            created_at=now,
            expires_at=now + AUTH_TRANSACTION_TTL,
        )
        try:
            url = await telegram.authorization_url(
                state=state,
                code_challenge=s256(self._derive(transaction.id, "pkce")),
                nonce=self._derive(transaction.id, "nonce"),
            )
        except TelegramUnavailableError as exc:
            raise errors.ProviderUnavailableError from exc
        self._db.add(transaction)
        await self._db.commit()
        return BrowserAuthStartResponse(
            transaction_id=transaction.id, authorization_url=url, expires_at=transaction.expires_at
        )

    async def telegram_link_start(
        self, principal: Principal, code_challenge: str, password: str | None
    ) -> BrowserAuthStartResponse:
        self._telegram()
        await self._require_recent_auth(principal, password, "identity_link_failed")
        if await self._identity_of(principal.user.id, "telegram") is not None:
            raise errors.IdentityAlreadyLinkedError
        return await self.telegram_start(
            code_challenge, None, purpose="link", user_id=principal.user.id
        )

    async def telegram_callback(
        self, code: str | None, state: str | None, error: str | None
    ) -> str:
        """Handles Telegram's redirect; returns the app URL to send the browser to.

        The state is single-use: it is consumed before Telegram is contacted, so a replayed
        callback finds nothing to continue. The app URL carries only the transaction id and a
        single-use handoff code, never LifePilot or Telegram tokens.
        """
        if not state:
            return self._app_redirect(status="failed")
        now = utcnow()
        transaction = (
            await self._db.execute(
                select(ExternalAuthTransaction)
                .where(ExternalAuthTransaction.state_hash == self._hash(state))
                .with_for_update()
            )
        ).scalar_one_or_none()
        if (
            transaction is None
            or transaction.provider != "telegram"
            or transaction.status != "started"
            or transaction.expires_at <= now
        ):
            return self._app_redirect(status="expired")
        tid = str(transaction.id)
        transaction.status = "failed"
        telegram = self._telegram_auth
        if error or not code or telegram is None:
            transaction.failure = "cancelled" if error == "access_denied" else "failed"
            await self._db.commit()
            return self._app_redirect(transaction_id=tid, status=transaction.failure)
        transaction.failure = "incomplete"  # consumed now; replaced below on success
        await self._db.commit()
        try:
            id_token = await telegram.exchange_code(code, self._derive(transaction.id, "pkce"))
            claims = await telegram.verify_id_token(id_token, self._derive(transaction.id, "nonce"))
        except ExternalTokenError as exc:
            # Our fixed reason ("nonce", "stale token"...) and the library error type only;
            # never the token, its claims or provider messages.
            logger.warning(
                "telegram_token_rejected",
                reason=str(exc),
                cause=type(exc.__cause__).__name__ if exc.__cause__ else None,
            )
            return await self._fail_transaction(transaction, "failed")
        except TelegramUnavailableError as exc:
            logger.warning("telegram_unavailable", reason=str(exc))
            return await self._fail_transaction(transaction, "unavailable")
        handoff = secrets.token_urlsafe(32)
        transaction.status = "authorized"
        transaction.failure = None
        transaction.provider_subject = claims.subject
        transaction.profile_name = claims.name if transaction.purpose == "login" else None
        transaction.handoff_hash = self._hash(handoff)
        transaction.expires_at = utcnow() + HANDOFF_TTL
        await self._db.commit()
        return self._app_redirect(transaction_id=tid, handoff=handoff, status="ok")

    async def _fail_transaction(self, transaction: ExternalAuthTransaction, failure: str) -> str:
        transaction.failure = failure
        await self._db.commit()
        return self._app_redirect(transaction_id=str(transaction.id), status=failure)

    async def _consume_handoff(
        self,
        transaction_id: uuid.UUID,
        handoff: str,
        verifier: str,
        purpose: str,
        user_id: uuid.UUID | None = None,
    ) -> tuple[ExternalAuthTransaction, str, str | None]:
        """Single use. The handoff proves the browser step; the verifier proves it is the app
        that started the attempt (an app intercepting the redirect cannot finish it)."""
        now = utcnow()
        transaction = (
            await self._db.execute(
                select(ExternalAuthTransaction)
                .where(ExternalAuthTransaction.id == transaction_id)
                .with_for_update()
            )
        ).scalar_one_or_none()
        if (
            transaction is None
            or transaction.provider != "telegram"
            or transaction.purpose != purpose
            or transaction.user_id != user_id
            or transaction.status != "authorized"
            or transaction.expires_at <= now
            or transaction.handoff_hash is None
            or transaction.provider_subject is None
            or not constant_time_equals(transaction.handoff_hash, self._hash(handoff))
        ):
            raise errors.AuthTransactionInvalidError
        subject, name = transaction.provider_subject, transaction.profile_name
        # Data minimisation: the subject and name are not kept on the transaction.
        transaction.provider_subject = None
        transaction.profile_name = None
        if not constant_time_equals(transaction.app_challenge, s256(verifier)):
            transaction.status = "failed"
            transaction.failure = "pkce"
            self._audit("external_auth_pkce_failed", transaction.user_id, provider="telegram")
            await self._db.commit()
            raise errors.AuthTransactionInvalidError
        transaction.status = "completed"
        transaction.completed_at = now
        return transaction, subject, name

    async def telegram_complete(
        self, transaction_id: uuid.UUID, handoff: str, verifier: str
    ) -> TokenResponse:
        self._telegram()
        transaction, subject, name = await self._consume_handoff(
            transaction_id, handoff, verifier, "login"
        )
        identity = await self._identity_by_subject("telegram", subject)
        if identity is not None:
            user = await self._db.get(User, identity.user_id)
            if user is None:
                raise errors.AuthTransactionInvalidError
            if user.account_status != "active":
                await self._db.commit()
                raise errors.AccountDisabledError
        else:
            # Email-less account: nothing is invented and no email is marked verified.
            user = User(email=None, normalized_email=None)
            self._db.add(user)
            await self._db.flush()
            self._db.add(UserProfile(user_id=user.id, display_name=name))
            self._db.add(
                ExternalIdentity(user_id=user.id, provider="telegram", provider_subject=subject)
            )
            try:
                await self._db.flush()
            except IntegrityError as exc:  # the same Telegram account finished concurrently
                await self._db.rollback()
                raise errors.AuthTransactionInvalidError from exc
            self._audit("account_created", user.id, method="telegram")
        response = await self._new_session(user, transaction.device_label)
        self._audit("login_succeeded", user.id, response.session_id, method="telegram")
        await self._db.commit()
        return response

    async def telegram_link_complete(
        self, principal: Principal, transaction_id: uuid.UUID, handoff: str, verifier: str
    ) -> UserResponse:
        self._telegram()
        user = principal.user
        _, subject, _ = await self._consume_handoff(
            transaction_id, handoff, verifier, "link", user_id=user.id
        )
        existing = await self._identity_by_subject("telegram", subject)
        if existing is not None and existing.user_id != user.id:
            # Never merge accounts: this Telegram account already signs in elsewhere.
            self._audit(
                "identity_link_rejected", user.id, principal.session.id, provider="telegram"
            )
            await self._db.commit()
            raise errors.IdentityInUseError
        if existing is None:
            if await self._identity_of(user.id, "telegram") is not None:
                await self._db.commit()
                raise errors.IdentityAlreadyLinkedError
            self._db.add(
                ExternalIdentity(user_id=user.id, provider="telegram", provider_subject=subject)
            )
            self._audit("identity_linked", user.id, principal.session.id, provider="telegram")
        await self._db.commit()
        return await self.user_response(user)
