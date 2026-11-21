"""Identity HTTP endpoints. Routers validate, rate-limit and delegate to the service."""

from __future__ import annotations

import uuid
from typing import Any

from fastapi import APIRouter, Depends, Response, status

from app.api.deps import CurrentPrincipal, Identity, Limits, no_store
from app.core.errors import ErrorResponse, NotFoundError
from app.modules.identity.schemas import (
    AcceptedResponse,
    ChangePasswordRequest,
    DeleteAccountRequest,
    EmailRequest,
    ExternalLoginRequest,
    LoginRequest,
    RefreshRequest,
    RegisterRequest,
    ResetPasswordRequest,
    SessionListResponse,
    StatusResponse,
    TokenResponse,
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


@users_router.get("/me")
async def get_me(principal: CurrentPrincipal, service: Identity) -> UserResponse:
    return await service.user_response(principal.user)


@users_router.patch("/me")
async def update_me(
    body: UpdateMeRequest, principal: CurrentPrincipal, service: Identity
) -> UserResponse:
    return await service.update_me(principal, body.model_dump(include=body.model_fields_set))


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
