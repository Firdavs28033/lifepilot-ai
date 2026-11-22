"""Identity HTTP endpoints. Routers validate, rate-limit and delegate to the service."""

from __future__ import annotations

import uuid
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Query, Response, status
from fastapi.responses import RedirectResponse

from app.api.deps import CurrentPrincipal, Identity, Limits, no_store
from app.core.errors import ErrorResponse, NotFoundError
from app.modules.identity.schemas import (
    AcceptedResponse,
    AddEmailRequest,
    BrowserAuthCompleteRequest,
    BrowserAuthStartRequest,
    BrowserAuthStartResponse,
    ChangePasswordRequest,
    ConfirmEmailRequest,
    DeleteAccountRequest,
    EmailRequest,
    ExternalLoginRequest,
    LinkStartRequest,
    LoginRequest,
    ProvidersResponse,
    RefreshRequest,
    RegisterRequest,
    ResetPasswordRequest,
    SessionListResponse,
    StatusResponse,
    TokenResponse,
    UnlinkRequest,
    UpdateMeRequest,
    UserResponse,
    VerifyEmailRequest,
    normalize_email,
)

_errors: dict[int | str, dict[str, Any]] = {
    code: {"model": ErrorResponse} for code in (400, 401, 403, 404, 409, 422, 429, 503)
}

auth_router = APIRouter(
    prefix="/auth", tags=["auth"], dependencies=[Depends(no_store)], responses=_errors
)
users_router = APIRouter(
    prefix="/users", tags=["users"], dependencies=[Depends(no_store)], responses=_errors
)

PROVIDERS = ("google", "apple")
LINKABLE_PROVIDERS = ("google", "apple", "telegram")
QueryParam = Annotated[str | None, Query(max_length=2048)]


@auth_router.post("/register", status_code=status.HTTP_202_ACCEPTED)
async def register(body: RegisterRequest, service: Identity, limit: Limits) -> AcceptedResponse:
    await limit("register_ip", limit.ip)
    await service.register(body.email, body.password, body.display_name, body.preferred_language)
    return AcceptedResponse()


@auth_router.post("/verify-email")
async def verify_email(
    body: VerifyEmailRequest, service: Identity, limit: Limits
) -> StatusResponse:
    await limit("verify_account", normalize_email(body.email))
    await service.verify_email(body.email, body.code)
    return StatusResponse(status="verified")


@auth_router.post("/resend-verification", status_code=status.HTTP_202_ACCEPTED)
async def resend_verification(
    body: EmailRequest, service: Identity, limit: Limits
) -> AcceptedResponse:
    await limit("resend_ip", limit.ip)
    await limit("resend_account", normalize_email(body.email))
    await service.resend_verification(body.email)
    return AcceptedResponse()


@auth_router.post("/login")
async def login(body: LoginRequest, service: Identity, limit: Limits) -> TokenResponse:
    await limit("login_ip", limit.ip)
    await limit("login_account", normalize_email(body.email))
    return await service.login(body.email, body.password, body.device_label)


@auth_router.post("/refresh")
async def refresh(body: RefreshRequest, service: Identity, limit: Limits) -> TokenResponse:
    await limit("refresh_ip", limit.ip)
    return await service.refresh(body.refresh_token)


@auth_router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
async def logout(principal: CurrentPrincipal, service: Identity) -> Response:
    await service.logout(principal)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@auth_router.post("/logout-all", status_code=status.HTTP_204_NO_CONTENT)
async def logout_all(principal: CurrentPrincipal, service: Identity) -> Response:
    await service.logout_all(principal)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@auth_router.post("/forgot-password", status_code=status.HTTP_202_ACCEPTED)
async def forgot_password(body: EmailRequest, service: Identity, limit: Limits) -> AcceptedResponse:
    await limit("forgot_ip", limit.ip)
    await limit("forgot_account", normalize_email(body.email))
    await service.forgot_password(body.email)
    return AcceptedResponse()


@auth_router.post("/reset-password")
async def reset_password(
    body: ResetPasswordRequest, service: Identity, limit: Limits
) -> StatusResponse:
    await limit("reset_account", normalize_email(body.email))
    await service.reset_password(body.email, body.code, body.new_password)
    return StatusResponse(status="password_reset")


@auth_router.post("/change-password")
async def change_password(
    body: ChangePasswordRequest, principal: CurrentPrincipal, service: Identity, limit: Limits
) -> StatusResponse:
    await limit("login_account", f"user:{principal.user.id}")
    await service.change_password(principal, body.current_password, body.new_password)
    return StatusResponse(status="password_changed")


@auth_router.get("/sessions")
async def list_sessions(principal: CurrentPrincipal, service: Identity) -> SessionListResponse:
    return SessionListResponse(sessions=await service.list_sessions(principal))


@auth_router.delete("/sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
async def revoke_session(
    session_id: uuid.UUID, principal: CurrentPrincipal, service: Identity
) -> Response:
    await service.revoke_session(principal, session_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@auth_router.post("/oauth/{provider}")
async def external_login(
    provider: str, body: ExternalLoginRequest, service: Identity, limit: Limits
) -> TokenResponse:
    if provider not in PROVIDERS:
        raise NotFoundError
    await limit("oauth_ip", limit.ip)
    return await service.external_login(provider, body.id_token, body.nonce, body.device_label)


@auth_router.get("/providers")
async def providers(service: Identity) -> ProvidersResponse:
    return service.providers()


# ---- Telegram (docs/TELEGRAM_AUTH_SETUP.md) ------------------------------------------------


@auth_router.post("/telegram/start")
async def telegram_start(
    body: BrowserAuthStartRequest, service: Identity, limit: Limits
) -> BrowserAuthStartResponse:
    await limit("oauth_ip", limit.ip)
    return await service.telegram_start(body.code_challenge, body.device_label)


@auth_router.get("/telegram/callback", include_in_schema=False)
async def telegram_callback(
    service: Identity,
    limit: Limits,
    code: QueryParam = None,
    state: QueryParam = None,
    error: QueryParam = None,
) -> RedirectResponse:
    """Telegram redirects the browser here; the browser is sent back to the app."""
    await limit("oauth_ip", limit.ip)
    target = await service.telegram_callback(code, state, error)
    return RedirectResponse(
        target,
        status_code=status.HTTP_302_FOUND,
        headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"},
    )


@auth_router.post("/telegram/complete")
async def telegram_complete(
    body: BrowserAuthCompleteRequest, service: Identity, limit: Limits
) -> TokenResponse:
    await limit("oauth_ip", limit.ip)
    return await service.telegram_complete(
        body.transaction_id, body.handoff_code, body.code_verifier
    )


@auth_router.post("/identities/telegram/link")
async def telegram_link_start(
    body: LinkStartRequest, principal: CurrentPrincipal, service: Identity, limit: Limits
) -> BrowserAuthStartResponse:
    await limit("login_account", f"user:{principal.user.id}")
    return await service.telegram_link_start(principal, body.code_challenge, body.password)


@auth_router.post("/identities/telegram/link/complete")
async def telegram_link_complete(
    body: BrowserAuthCompleteRequest,
    principal: CurrentPrincipal,
    service: Identity,
    limit: Limits,
) -> UserResponse:
    await limit("login_account", f"user:{principal.user.id}")
    return await service.telegram_link_complete(
        principal, body.transaction_id, body.handoff_code, body.code_verifier
    )


@auth_router.delete("/identities/{provider}")
async def unlink_identity(
    provider: str,
    body: UnlinkRequest,
    principal: CurrentPrincipal,
    service: Identity,
    limit: Limits,
) -> UserResponse:
    if provider not in LINKABLE_PROVIDERS:
        raise NotFoundError
    await limit("login_account", f"user:{principal.user.id}")
    return await service.unlink_identity(principal, provider, body.password)


@users_router.get("/me")
async def get_me(principal: CurrentPrincipal, service: Identity) -> UserResponse:
    return await service.user_response(principal.user)


@users_router.patch("/me")
async def update_me(
    body: UpdateMeRequest, principal: CurrentPrincipal, service: Identity
) -> UserResponse:
    return await service.update_me(principal, body.model_dump(include=body.model_fields_set))


@users_router.post("/me/email", status_code=status.HTTP_202_ACCEPTED)
async def add_email(
    body: AddEmailRequest, principal: CurrentPrincipal, service: Identity, limit: Limits
) -> AcceptedResponse:
    await limit("resend_account", f"user:{principal.user.id}")
    await service.add_email(principal, body.email)
    return AcceptedResponse()


@users_router.post("/me/email/verify")
async def confirm_email(
    body: ConfirmEmailRequest, principal: CurrentPrincipal, service: Identity, limit: Limits
) -> UserResponse:
    await limit("verify_account", f"user:{principal.user.id}")
    return await service.confirm_email(principal, body.code)


@users_router.get("/me/export")
async def export_me(principal: CurrentPrincipal, service: Identity) -> dict[str, Any]:
    return await service.export(principal)


@users_router.delete("/me", status_code=status.HTTP_204_NO_CONTENT)
async def delete_me(
    body: DeleteAccountRequest, principal: CurrentPrincipal, service: Identity, limit: Limits
) -> Response:
    await limit("login_account", f"user:{principal.user.id}")
    await service.delete_account(principal, body.password)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
