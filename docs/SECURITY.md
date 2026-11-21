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

## 3. Phase 04 identity & authentication controls

Design: `AUTHENTICATION.md`. Threats and mitigations: `THREAT_MODEL.md`. "Tested" means an
automated test in this repository exercises the control (backend: `services/backend/tests`,
mobile: `apps/mobile/test`); nothing here is externally audited.

| Control | Status | Where |
|---------|--------|-------|
| Argon2id password hashing (argon2-cffi defaults), rehash on login, 10–256 chars, byte cap before hashing, no composition rules | Implemented + tested | `app/core/security.py` |
| Dummy hash for unknown emails (no timing oracle); identical login error | Implemented + tested | `IdentityService.login` |
| No account enumeration: generic `202` for register / resend / forgot | Implemented + tested | `modules/identity/router.py` |
| JWT access tokens: HS256 pinned, `kid`, `iss`/`aud`/`exp`/`nbf`/`sub`/`sid`/`typ` required, 15 min, `none` and unknown keys rejected, key rotation | Implemented + tested | `AccessTokenService` |
| Every authenticated request re-checks session (revocation) and account status | Implemented + tested | `app/api/deps.py` |
| Opaque refresh tokens stored only as HMAC-SHA256 (`TOKEN_HASH_KEY`); rotation on every use; replay after 20 s revokes the family; race within 20 s → `409` | Implemented + tested (SQLite and real PostgreSQL concurrency) | `IdentityService.refresh` |
| 30-day absolute session lifetime; logout, logout-all, per-session revocation (own sessions only, others → 404) | Implemented + tested | service + router |
| Password change revokes other sessions; password reset revokes all | Implemented + tested | service |
| One-time codes (verify / reset): 8 chars (~40 bits), 30 min, 5 attempts, single use, newest only, HMAC-stored | Implemented + tested | service |
| Rate limits per IP and per account (fixed window, temporary; Redis in deployments) | Implemented + tested (in-memory and real Redis) | `app/core/rate_limit.py` |
| `X-Forwarded-For` honoured only from `TRUSTED_PROXIES` (right-most untrusted hop) | Implemented + tested | `client_ip` |
| Mass-assignment protection (`extra="forbid"`; whitelisted profile fields) | Implemented + tested | `schemas.py` |
| `Cache-Control: no-store` on auth/user responses; `WWW-Authenticate: Bearer` on 401; `Retry-After` on 429 | Implemented + tested | `deps.no_store`, `errors.py` |
| Security audit events (type, ids, non-secret details; no emails, IPs, tokens, codes) | Implemented + tested | `security_audit_events` |
| Account export (JSON, own data only, no hashes) and deletion (password or recent sign-in; cascades; audit anonymised) | Implemented + tested | `/users/me/export`, `DELETE /users/me` |
| App refuses to start with missing/weak keys; capture email and in-memory limiter refused in production | Implemented + tested | `Settings.security_config_errors` |
| Email via provider-independent `EmailService`; capture transport for dev/test | Implemented; **SMTP delivery not tested against a real provider** | `app/infrastructure/email.py` |
| Google / Apple ID-token verification (JWKS, `iss`, `aud`, `exp`, nonce); no auto-link by email | Implemented + tested with locally generated keys; **configuration-blocked, not verified with real providers** | `modules/identity/external.py` |
| Mobile: refresh token in Keystore/Keychain (`flutter_secure_storage`), access token in memory only, never SharedPreferences/SQLite/logs | Implemented + tested (in-memory store double) | `core/auth/session_store.dart` |
| Mobile: secure-storage files excluded from Android cloud backup and device transfer | Implemented (config; not device-verified) | `res/xml/backup_rules.xml`, `data_extraction_rules.xml` |
| Mobile: single-flight refresh; retry once, idempotent requests only; network errors never sign out | Implemented + tested | `AuthInterceptor`, `AccountController` |
| Mobile: per-account local workspaces; sign-out shows guest data; explicit choice at first sign-in; nothing uploaded | Implemented + tested | `core/data/workspace.dart`, `app/bootstrap.dart` |
| Tokens never in URLs; email never in route paths (navigation state only) | Implemented | `AccountApi`, `AppRoutes` |

### Not implemented (future)

MFA (TOTP, then WebAuthn/passkeys), breached-password screening, asymmetric (EdDSA) token
signing, automated audit-event purge (180-day retention documented), device attestation,
certificate pinning, encrypted local workspaces (SQLCipher), account linking flow for
external identities.

## 4. Data protection roadmap

- Every user-owned row scoped by `user_id`; authorization enforced in the service layer;
  evaluate PostgreSQL RLS.
- Account deletion and export exist for identity data (Phase 04); they must be extended to
  every future server-side domain (AI memory, consents, synced life data) and a backup policy.
- TLS everywhere outside local dev; HSTS on public endpoints.
- Encryption at rest (managed DB) + evaluate field-level encryption for journal text.
- Audit log for security-relevant events exists (Phase 04); retention purge to be automated.
- Dependency scanning (Dependabot / pip-audit) and secret scanning in CI.

## 5. AI & integrations

No personal data is sent to any AI provider or third-party integration without explicit,
revocable user permission and a documented processing policy. See `AI_ARCHITECTURE.md`.

## 6. Reporting

A vulnerability disclosure process will be published before any public release.
