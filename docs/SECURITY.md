# Security & Privacy

LifePilot AI will hold highly personal information (plans, habits, journals,
health and finance data). Security and privacy are foundational requirements.

> **No compliance claim is made.** Nothing here has been externally audited or
> penetration-tested. Controls marked *Implemented* were verified only by the
> automated tests listed in `DEVELOPMENT_STATUS.md`.

## 1. Principles

Privacy by design · data minimization · least privilege · user data isolation ·
explicit consent for integrations and AI · no hidden monitoring · user-controlled
export and deletion · secure defaults.

## 2. Phase 01 controls

| Control | Status | Where |
|---------|--------|-------|
| No secrets in repo; `.env` git-ignored; placeholder `.env.example` | Implemented | `.gitignore`, `.env.example` |
| Compose fails without credentials (`${VAR:?}`) | Implemented | `docker-compose.yml` |
| Postgres/Redis on private network; host ports loopback-only | Implemented; **verified 2026-11-21** (`docker compose ps`: all ports `127.0.0.1`) | `docker-compose.yml`, CI check |
| Redis password required, not in command args | Implemented; **verified 2026-11-21** (unauthenticated `PING` → `NOAUTH`) | `docker-compose.yml` |
| Backend container runs as non-root | Implemented; **verified 2026-11-21** (`id` → `uid=999(app)`) | `Dockerfile` |
| Secrets typed `SecretStr` (masked in repr/logs) | Implemented + tested | `app/core/config.py` |
| Health/info return minimal data, no error details | Implemented + tested | `app/api/health.py`, `v1/info.py` |
| Readiness checks bounded by timeout | Implemented + tested | `app/api/health.py` |
| Standard error body; no internal messages; validation does not echo input | Implemented + tested | `app/core/errors.py` |
| Request log without headers/bodies/query strings/IPs | Implemented | `app/core/request_context.py` |
| Caller `X-Request-ID` sanitized | Implemented + tested | `app/core/request_context.py` |
| OpenAPI/docs disabled in production | Implemented + tested | `app/main.py` |
| CORS off unless explicitly configured; no credentials | Implemented | `app/main.py` |
| Mobile: no secrets in app; production API must be https | Implemented (tests written, **not run**) | `AppEnvironment` |
| Mobile: no HTTP logging interceptor | Implemented | `ApiClient` |
| CI workflows use read-only `contents` permission | Implemented | `.github/workflows` |

## 3. Future authentication requirements (Phase 02 — not implemented)

- **Passwords:** Argon2id (e.g. `argon2-cffi`), parameters tuned to ~50–100 ms on prod hardware;
  rehash on parameter change; breached-password check optional.
- **Access tokens:** short-lived (≈5–15 min), signed (EdDSA/ES256 or HS256 with rotated key),
  minimal claims (subject, session id, expiry, audience).
- **Refresh tokens:** opaque, random, stored hashed server-side, **rotated on every use**
  with reuse detection (reuse revokes the whole session family).
- **Mobile token storage:** iOS Keychain / Android Keystore (e.g. `flutter_secure_storage`);
  never SharedPreferences or logs.
- **Rate limiting:** per-IP and per-account on login, registration, password reset, token refresh
  (Redis-backed).
- **Sessions:** server-side session records; list and revoke devices; revoke all on password change.
- **MFA:** optional TOTP first; WebAuthn/passkeys later.
- Account enumeration resistance on login/reset responses.

## 4. Data protection roadmap

- Every user-owned row scoped by `user_id`; authorization enforced in the service layer;
  evaluate PostgreSQL RLS.
- **Account deletion** (hard delete after grace period, including AI memory and backups policy).
- **Personal data export** (machine-readable, includes AI memory and consents).
- TLS everywhere outside local dev; HSTS on public endpoints.
- Encryption at rest (managed DB) + evaluate field-level encryption for journal text.
- Audit log for security-relevant events (without content).
- Dependency scanning (Dependabot / pip-audit) and secret scanning in CI.

## 5. AI & integrations

No personal data is sent to any AI provider or third-party integration without explicit,
revocable user permission and a documented processing policy. See `AI_ARCHITECTURE.md`.

## 6. Reporting

A vulnerability disclosure process will be published before any public release.
