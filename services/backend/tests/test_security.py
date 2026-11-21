"""Security primitives: passwords, tokens, codes, rate limiting, settings validation."""

from __future__ import annotations

import base64
import json
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path

import jwt
import pytest
from pydantic import SecretStr
from starlette.requests import Request

from app.core.config import Environment
from app.core.rate_limit import (
    InMemoryRateLimiter,
    Limit,
    RateLimitedError,
    client_ip,
    enforce,
    subject_hash,
)
from app.core.security import (
    CODE_ALPHABET,
    CODE_LENGTH,
    AccessTokenError,
    AccessTokenService,
    hash_password,
    keyed_hash,
    new_one_time_code,
    new_refresh_token,
    normalize_code,
    password_needs_rehash,
    password_problem,
    verify_password,
)
from app.infrastructure.email import (
    CaptureEmailService,
    create_email_service,
    verification_email,
)
from tests.conftest import TEST_SIGNING_KEYS, make_settings

# ---- passwords ----------------------------------------------------------------------


def test_password_policy() -> None:
    assert password_problem("short") == "too_short"
    assert password_problem("a" * 9) == "too_short"
    assert password_problem("a" * 10) is None
    assert password_problem("correct horse battery") is None  # passphrases welcome
    assert password_problem("пароль-длинный-ok") is None  # Unicode
    assert password_problem("a" * 256) is None
    assert password_problem("a" * 257) == "too_long"
    # 256 four-byte characters are exactly 1 KiB: the byte cap is reached, not exceeded.
    assert password_problem("😀" * 256) is None
    assert password_problem("😀" * 257) == "too_long"


def test_password_hash_is_argon2id_and_verifies() -> None:
    hashed = hash_password("correct horse battery")
    assert hashed.startswith("$argon2id$")
    assert "correct horse battery" not in hashed
    assert verify_password(hashed, "correct horse battery")
    assert not verify_password(hashed, "wrong horse battery")
    assert not verify_password("not-a-hash", "whatever")
    assert not verify_password(hashed, "x" * 2000)  # oversized input rejected before hashing
    assert not password_needs_rehash(hashed)


def test_hashes_not_plaintext_and_keyed() -> None:
    token = new_refresh_token()
    assert token.startswith("lprt_") and len(token) > 40
    assert new_refresh_token() != token
    digest = keyed_hash(b"k" * 32, token)
    assert token not in digest and len(digest) == 64
    assert keyed_hash(b"j" * 32, token) != digest  # a database dump alone is not enough


def test_one_time_codes() -> None:
    codes = {new_one_time_code() for _ in range(200)}
    assert len(codes) == 200
    for code in codes:
        assert len(code) == CODE_LENGTH and set(code) <= set(CODE_ALPHABET)
    assert normalize_code(" abcd-2345 ") == "ABCD2345"


# ---- access tokens --------------------------------------------------------------------


@pytest.fixture
def tokens() -> AccessTokenService:
    return AccessTokenService(make_settings())


def _ids() -> tuple[uuid.UUID, uuid.UUID]:
    return uuid.uuid4(), uuid.uuid4()


def test_access_token_roundtrip(tokens: AccessTokenService) -> None:
    user_id, session_id = _ids()
    issued = tokens.issue(user_id, session_id)
    claims = tokens.verify(issued.token)
    assert claims.user_id == user_id and claims.session_id == session_id
    assert jwt.get_unverified_header(issued.token)["kid"] == "test-k1"
    payload = jwt.decode(issued.token, options={"verify_signature": False})
    assert payload["exp"] - payload["iat"] == 900
    assert {"iss", "aud", "sub", "sid", "iat", "nbf", "exp", "jti", "typ"} <= set(payload)


def test_access_token_expired(tokens: AccessTokenService) -> None:
    issued = tokens.issue(*_ids(), now=datetime.now(UTC) - timedelta(minutes=20))
    with pytest.raises(AccessTokenError) as exc:
        tokens.verify(issued.token)
    assert exc.value.reason == "expired"


def _forge(payload: dict, key: bytes, kid: str = "test-k1", alg: str = "HS256") -> str:
    return jwt.encode(payload, key, algorithm=alg, headers={"kid": kid})


def _valid_payload() -> dict:
    now = int(datetime.now(UTC).timestamp())
    return {
        "iss": "lifepilot-api",
        "aud": "lifepilot-mobile",
        "sub": str(uuid.uuid4()),
        "sid": str(uuid.uuid4()),
        "iat": now,
        "nbf": now,
        "exp": now + 600,
        "jti": "x",
        "typ": "access",
    }


KEY = ("t" * 48).encode()


@pytest.mark.parametrize(
    ("mutate", "kid"),
    [
        (lambda p: p.update(aud="someone-else"), "test-k1"),
        (lambda p: p.update(iss="evil"), "test-k1"),
        (lambda p: p.update(typ="refresh"), "test-k1"),
        (lambda p: p.pop("sid"), "test-k1"),
        (lambda p: p.pop("exp"), "test-k1"),
        (lambda p: p.update(sub="not-a-uuid"), "test-k1"),
        (lambda p: None, "unknown-kid"),
    ],
)
def test_access_token_rejects_bad_claims(tokens: AccessTokenService, mutate, kid: str) -> None:
    payload = _valid_payload()
    mutate(payload)
    with pytest.raises(AccessTokenError) as exc:
        tokens.verify(_forge(payload, KEY, kid=kid))
    assert exc.value.reason == "invalid"


def test_access_token_rejects_wrong_key_and_tampering(tokens: AccessTokenService) -> None:
    with pytest.raises(AccessTokenError):
        tokens.verify(_forge(_valid_payload(), b"w" * 48))
    good = tokens.issue(*_ids()).token
    header, payload, signature = good.split(".")
    claims = json.loads(base64.urlsafe_b64decode(payload + "=="))
    claims["sub"] = str(uuid.uuid4())
    tampered = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    with pytest.raises(AccessTokenError):
        tokens.verify(f"{header}.{tampered}.{signature}")
    with pytest.raises(AccessTokenError):
        tokens.verify("garbage")


def test_access_token_rejects_alg_none(tokens: AccessTokenService) -> None:
    unsigned = jwt.encode(_valid_payload(), key=None, algorithm="none", headers={"kid": "test-k1"})
    with pytest.raises(AccessTokenError):
        tokens.verify(unsigned)


def test_signing_key_rotation() -> None:
    old = AccessTokenService(make_settings(jwt_active_kid="test-k0"))
    new = AccessTokenService(make_settings(jwt_active_kid="test-k1"))
    token = old.issue(*_ids()).token
    assert new.verify(token)  # both keys listed: old tokens stay valid during rotation
    only_new = AccessTokenService(
        make_settings(jwt_signing_keys=SecretStr("test-k1:" + "t" * 48), jwt_active_kid="test-k1")
    )
    with pytest.raises(AccessTokenError):
        only_new.verify(token)  # old key removed: its tokens stop verifying


# ---- settings validation --------------------------------------------------------------


def test_security_config_errors() -> None:
    assert make_settings().security_config_errors() == []
    assert make_settings(jwt_signing_keys=None).security_config_errors()
    assert make_settings(
        jwt_signing_keys=SecretStr("k:short"), jwt_active_kid="k"
    ).security_config_errors()
    assert make_settings(jwt_signing_keys=SecretStr("nocolon")).security_config_errors()
    assert make_settings(jwt_active_kid="missing").security_config_errors()
    assert make_settings(token_hash_key=SecretStr("short")).security_config_errors()
    prod = make_settings(app_env=Environment.PRODUCTION)
    problems = " ".join(prod.security_config_errors())
    assert "EMAIL_TRANSPORT" in problems and "RATE_LIMIT_BACKEND" in problems
    assert make_settings(email_transport="smtp").security_config_errors()
    # Messages never contain the secret values.
    assert "t" * 48 not in " ".join(
        make_settings(jwt_active_kid="missing").security_config_errors()
    )
    assert TEST_SIGNING_KEYS not in repr(make_settings())


def test_app_refuses_to_start_without_keys() -> None:
    from fastapi.testclient import TestClient

    from app.main import create_app

    app = create_app(make_settings(jwt_signing_keys=None, token_hash_key=None))
    with pytest.raises(RuntimeError) as exc, TestClient(app):
        pass
    assert "JWT_SIGNING_KEYS" in str(exc.value)


# ---- email --------------------------------------------------------------------------


def test_capture_email_refused_in_production() -> None:
    with pytest.raises(RuntimeError):
        create_email_service(make_settings(app_env=Environment.PRODUCTION))


async def test_capture_email_writes_eml(tmp_path: Path) -> None:
    service = CaptureEmailService(str(tmp_path))
    await service.send(verification_email("a@example.com", "ABCD2345", 30))
    files = list(tmp_path.glob("verify_email-*.eml"))
    assert len(files) == 1 and "ABCD2345" in files[0].read_text(encoding="utf-8")
    assert service.outbox[0].kind == "verify_email"


# ---- rate limiting and client IP -------------------------------------------------------


async def test_in_memory_rate_limiter_blocks_then_reports_retry_after() -> None:
    limiter = InMemoryRateLimiter()
    limit = Limit("t", 2, 60)
    await enforce(limiter, limit, "subject")
    await enforce(limiter, limit, "subject")
    with pytest.raises(RateLimitedError) as exc:
        await enforce(limiter, limit, "subject")
    assert 1 <= exc.value.retry_after <= 61
    await enforce(limiter, limit, "other-subject")  # independent subjects


def test_rate_limit_keys_hash_subjects() -> None:
    assert "a@example.com" not in subject_hash("a@example.com")


def _request(peer: str, forwarded: str | None = None) -> Request:
    headers = [(b"x-forwarded-for", forwarded.encode())] if forwarded else []
    return Request({"type": "http", "client": (peer, 1234), "headers": headers})


def test_client_ip_ignores_forwarded_header_from_untrusted_peer() -> None:
    assert client_ip(_request("203.0.113.9", "1.2.3.4"), []) == "203.0.113.9"
    assert client_ip(_request("203.0.113.9", "1.2.3.4"), ["10.0.0.1"]) == "203.0.113.9"


def test_client_ip_uses_rightmost_untrusted_hop_behind_trusted_proxy() -> None:
    proxies = ["10.0.0.1", "10.0.0.2"]
    # The client can prepend fake hops; only the hop the proxy appended counts.
    request = _request("10.0.0.1", "6.6.6.6, 198.51.100.7, 10.0.0.2")
    assert client_ip(request, proxies) == "198.51.100.7"
    assert client_ip(_request("10.0.0.1", "not-an-ip"), proxies) == "10.0.0.1"
    assert client_ip(_request("10.0.0.1"), proxies) == "10.0.0.1"
