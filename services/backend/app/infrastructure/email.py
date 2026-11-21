"""Provider-independent email delivery.

Transports:
* ``capture`` (development/test only; refused in production by settings validation): keeps
  messages in memory and optionally writes ``.eml`` files to ``EMAIL_CAPTURE_DIR``.
* ``smtp``: standard library ``smtplib`` (STARTTLS or implicit TLS) in a worker thread.
* ``disabled``: drops messages.

Logs never contain recipients, subjects, bodies or codes; only the message kind.
A future transactional provider (API based) implements the same ``EmailService`` protocol.
"""

from __future__ import annotations

import asyncio
import smtplib
import ssl
import uuid
from dataclasses import dataclass
from email.message import EmailMessage
from pathlib import Path
from typing import Protocol

from app.core.config import Settings
from app.core.logging import get_logger

logger = get_logger(__name__)


@dataclass(frozen=True)
class OutgoingEmail:
    to: str
    subject: str
    body: str
    kind: str  # e.g. "verify_email", "password_reset" (safe to log)


class EmailService(Protocol):
    async def send(self, message: OutgoingEmail) -> None: ...


class CaptureEmailService:
    """Development/test transport. Never used in production."""

    def __init__(self, capture_dir: str | None = None) -> None:
        self.outbox: list[OutgoingEmail] = []
        self._dir = Path(capture_dir) if capture_dir else None

    async def send(self, message: OutgoingEmail) -> None:
        self.outbox.append(message)
        if self._dir is not None:
            self._dir.mkdir(parents=True, exist_ok=True)
            (self._dir / f"{message.kind}-{uuid.uuid4().hex}.eml").write_text(
                f"To: {message.to}\nSubject: {message.subject}\n\n{message.body}\n",
                encoding="utf-8",
            )
        logger.info("email_captured", kind=message.kind)


class SmtpEmailService:
    def __init__(self, settings: Settings) -> None:
        self._settings = settings

    def _send_sync(self, message: OutgoingEmail) -> None:
        s = self._settings
        msg = EmailMessage()
        msg["From"] = s.email_from
        msg["To"] = message.to
        msg["Subject"] = message.subject
        msg.set_content(message.body)
        context = ssl.create_default_context()  # certificate verification stays on
        host = s.smtp_host or ""
        if s.smtp_use_tls:
            server: smtplib.SMTP = smtplib.SMTP_SSL(host, s.smtp_port, context=context, timeout=15)
        else:
            server = smtplib.SMTP(host, s.smtp_port, timeout=15)
        with server:
            if not s.smtp_use_tls and s.smtp_use_starttls:
                server.starttls(context=context)
            if s.smtp_username and s.smtp_password:
                server.login(s.smtp_username, s.smtp_password.get_secret_value())
            server.send_message(msg)

    async def send(self, message: OutgoingEmail) -> None:
        await asyncio.to_thread(self._send_sync, message)
        logger.info("email_sent", kind=message.kind)


class DisabledEmailService:
    async def send(self, message: OutgoingEmail) -> None:
        logger.info("email_dropped", kind=message.kind)


def create_email_service(settings: Settings) -> EmailService:
    if settings.email_transport == "smtp":
        return SmtpEmailService(settings)
    if settings.email_transport == "disabled":
        return DisabledEmailService()
    if settings.is_production:  # also blocked by Settings.security_config_errors
        raise RuntimeError("capture email transport is not allowed in production")
    return CaptureEmailService(settings.email_capture_dir)


# ---- Message templates (plain text; English for now, localised templates later) ------


def verification_email(to: str, code: str, minutes: int) -> OutgoingEmail:
    return OutgoingEmail(
        to=to,
        kind="verify_email",
        subject="Your LifePilot AI verification code",
        body=(
            f"Your verification code is: {code}\n\n"
            f"Enter it in the LifePilot AI app within {minutes} minutes.\n"
            "If you did not create an account, you can ignore this email."
        ),
    )


def existing_account_email(to: str) -> OutgoingEmail:
    return OutgoingEmail(
        to=to,
        kind="register_existing",
        subject="Someone tried to create a LifePilot AI account with your email",
        body=(
            "Someone tried to create a LifePilot AI account with this email address, which "
            "already has an account.\n\nIf it was you, sign in instead or reset your password. "
            "If not, you can ignore this email; your account was not changed."
        ),
    )


def password_reset_email(to: str, code: str, minutes: int) -> OutgoingEmail:
    return OutgoingEmail(
        to=to,
        kind="password_reset",
        subject="Your LifePilot AI password reset code",
        body=(
            f"Your password reset code is: {code}\n\n"
            f"Enter it in the LifePilot AI app within {minutes} minutes.\n"
            "If you did not request this, ignore this email; your password stays unchanged."
        ),
    )
