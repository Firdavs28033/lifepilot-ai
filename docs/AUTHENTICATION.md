# Authentication & Identity (Phase 04)

Status legend: **Implemented** · **Configuration-blocked** (code present, needs credentials) ·
**Planned** (later phase).

## 1. Principles

- **Guest first.** Every local feature (tasks, planner, goals, milestones, habits, local
  analytics) works without an account. Signing in never blocks, uploads or deletes local data.
- **Server is the authority** for identity. Locally cached identity is display-only.
- **No custom crypto.** Argon2id via `argon2-cffi`, JWT via `PyJWT`, randomness via
  `secrets`, HMAC via `hmac`/`hashlib`.
- **Nothing secret is stored or logged in clear:** no passwords, refresh tokens, codes or
  email bodies in logs; refresh tokens and one-time codes are stored only as keyed hashes.

## 2. Components

| Layer | Location | Responsibility |
|-------|----------|----------------|
| Security primitives | `app/core/security.py` | Argon2id hashing/rehash, HMAC token hashing, JWT issue/verify, random tokens and codes |
| Rate limiting | `app/core/rate_limit.py` | Fixed-window limiter (Redis in deployments, in-memory for tests), client-IP resolution with trusted proxies |
| Email | `app/infrastructure/email.py` | `EmailService` interface; `capture` (dev/test only), `smtp`, `disabled` transports |
| Identity module | `app/modules/identity/` | models, schemas, service (business rules), routers, external identity verifiers |
| Authorization | `app/api/deps.py` | `current_principal` dependency: token → session → user, status checks |
| Mobile | `apps/mobile/lib/features/account/`, `core/auth/`, `core/data/workspace.dart`, `app/bootstrap.dart` | secure session store, auth interceptor, account API + controller, workspaces, screens |

## 3. Tokens and sessions

| Item | Decision |
|------|----------|
| Access token | JWT, `HS256`, **15 min** (`ACCESS_TOKEN_TTL_SECONDS`). Header `kid`. Claims: `iss`, `aud`, `sub` (user id), `sid` (session id), `iat`, `nbf`, `exp`, `jti`, `typ=access`. Verification pins the algorithm list to `["HS256"]` (no `none`), requires all claims, checks issuer and audience, 10 s leeway. Every request also loads the session and user: a revoked session or a deleted/disabled account is rejected immediately, not after token expiry. |
| Signing keys | `JWT_SIGNING_KEYS="kid1:secret1,kid2:secret2"` (each secret ≥ 32 bytes) and `JWT_ACTIVE_KID`. New tokens use the active key; all listed keys verify. **Rotation:** add a new key, switch `JWT_ACTIVE_KID`, remove the old key after 15 min. |
| Refresh token | Opaque, 256-bit random (`secrets.token_urlsafe(32)`, prefix `lprt_`). Stored only as `HMAC-SHA256(TOKEN_HASH_KEY, token)`. |
| Session | One `auth_sessions` row per login = one token family (`token_family_id`). Absolute lifetime **30 days** (`REFRESH_SESSION_TTL_DAYS`), no sliding extension. |
| Rotation | Every refresh issues a new refresh token; the old hash moves to `auth_refresh_token_history`. The row is locked (`SELECT … FOR UPDATE`) so concurrent refreshes serialise. |
| Concurrent duplicate | A just-rotated token presented again within **20 s** (`REFRESH_REUSE_GRACE_SECONDS`) gets `409 refresh_conflict` (retry with the newest token); the family is **not** revoked. The mobile client's single-flight refresh normally prevents this. |
| Replay | A rotated token presented after the grace window = **confirmed replay** → the whole family (session) is revoked, an audit event is written, `401 refresh_token_reused`. |
| Logout | `logout` revokes the current session; `logout-all` revokes every session of the user; password change revokes all *other* sessions; password reset revokes **all** sessions. |

## 4. Password policy

- Argon2id (`argon2-cffi` defaults: t=3, m=64 MiB, p=4); parameters live in one place and
  `check_needs_rehash` upgrades stored hashes on the next successful login.
- **Length 10–256 characters**, any characters (passphrases, Unicode, spaces, pasting and
  password managers supported). No composition rules (NIST SP 800-63B). Inputs above 256
  characters (or 1 KiB) are rejected *before* hashing to prevent resource exhaustion.
- Unknown-email logins still run a dummy Argon2 verification so response time does not reveal
  whether an account exists.
- Passwords are never logged, echoed in validation errors, or returned.

## 5. Email verification and password recovery

- **Mechanism: one-time codes typed into the app**, not links. An 8-character code from a
  31-symbol alphabet without look-alikes (~40 bits), single use, **30 min** expiry, at most
  5 wrong attempts per code, previous unused codes invalidated when a new one is issued,
  stored as HMAC hashes. Rationale: no deep-link interception (custom URL schemes can be claimed
  by other Android apps), and access or refresh tokens never appear in URLs. Verified
  HTTPS App Links can be added later.
- **No account enumeration:** `register`, `resend-verification` and `forgot-password` always
  return the same `202` body. Registering an existing address sends that address a notice
  instead of creating an account.
- Flow: `register` (202) → app calls `login` → signed in as *unverified* → user enters the
  code → `verify-email`. Unverified accounts can sign in; features that will require a
  verified email (sync) check `email_verified`.
- **Email transports:** `capture` writes messages to an in-memory outbox and, if
  `EMAIL_CAPTURE_DIR` is set, to `.eml` files, and **refuses to start when
  `APP_ENV=production`**. `smtp` uses `smtplib` with STARTTLS/TLS from env settings.
  `disabled` drops messages. **Real SMTP delivery has not been tested in this phase.**

## 6. API (all under `/api/v1`)

| Method & path | Auth | Purpose |
|---------------|------|---------|
| `POST /auth/register` | – | Create account (generic 202) |
| `POST /auth/verify-email` | – | `{email, code}` → marks verified |
| `POST /auth/resend-verification` | – | Generic 202 |
| `POST /auth/login` | – | `{email, password, device_label?}` → access + refresh token |
| `POST /auth/refresh` | – | `{refresh_token}` → rotated pair |
| `POST /auth/logout` | access | Revoke current session |
| `POST /auth/logout-all` | access | Revoke all sessions |
| `POST /auth/forgot-password` | – | Generic 202 |
| `POST /auth/reset-password` | – | `{email, code, new_password}` → revokes all sessions |
| `POST /auth/change-password` | access | `{current_password, new_password}` → revokes other sessions |
| `GET /auth/sessions` | access | Own sessions (no token material) |
| `DELETE /auth/sessions/{id}` | access | Revoke one own session (404 for others') |
| `POST /auth/oauth/{provider}` | – | `{id_token, nonce}`; **503 `provider_not_configured`** until configured |
| `GET /auth/providers` | – | `{google, apple, telegram}` availability (Prompt 006.2) |
| `POST /auth/telegram/start` · `GET /auth/telegram/callback` · `POST /auth/telegram/complete` | – | Telegram OIDC code flow + PKCE, handoff to the app (TELEGRAM_AUTH_SETUP.md) |
| `POST /auth/identities/telegram/link` · `…/link/complete` | access + password or recent sign-in | Explicit linking to the signed-in account |
| `DELETE /auth/identities/{provider}` | access + password or recent sign-in | Unlink; refuses the last sign-in method (`409 last_login_method`) |
| `POST /users/me/email` · `POST /users/me/email/verify` | access | Email-less accounts add an email (pending until the code is verified) |
| `GET /users/me` | access | Account + profile |
| `PATCH /users/me` | access | `display_name`, `preferred_language`, `timezone` only (extra fields → 422) |
| `GET /users/me/export` | access | JSON export (`lifepilot.account-export.v1`) |
| `DELETE /users/me` | access | `{password}` (or a sign-in from the last 5 min for passwordless accounts) |

## 7. Data model (see DATABASE_SCHEMA.md, section B)

`users`, `user_profiles`, `auth_sessions`, `auth_refresh_token_history`,
`external_identities`, `email_verification_tokens`, `password_reset_tokens`,
`security_audit_events`.

**Deliberate deviation from the Phase 04 prompt:** `display_name`, `locale` and `timezone`
are stored **only** in `user_profiles` (as `display_name`, `preferred_language`, `timezone`)
instead of in both tables, to keep one source of truth. `users` keeps identity and status
fields.

## 8. External identity (Google, Apple)

- Provider-independent interface `IdentityProvider.verify(id_token, nonce)`; implementations
  verify the ID token signature against the provider's JWKS and check `iss`, `aud` (configured
  client IDs), `exp`, `iat` and `nonce`. The stable identity is `(provider, sub)`.
- Never auto-links by email: if an account with that email exists and is not yet linked, the
  API returns `409 account_link_required` (linking needs the existing password, Phase 05).
- **Configuration-blocked:** without `GOOGLE_CLIENT_IDS` / `APPLE_CLIENT_IDS` the endpoint
  returns 503 and the app shows the buttons as unavailable. Verification logic is tested with
  locally generated keys; real provider sign-in is **not verified**. Setup:
  EXTERNAL_IDENTITY_SETUP.md.

## 8a. Telegram sign-in (Prompt 006.2)

- Backend-managed OpenID Connect Authorization Code flow with PKCE S256 in the system browser;
  server-side code exchange with the client secret; ID token verified against Telegram's JWKS
  (RS256 pinned, `iss`, `aud` = client ID, `exp`, `iat` ≤ 10 min old, `sub`, `nonce` when
  present). Identity = (`telegram`, `sub`); usernames are never identities.
- The callback returns to the app with a single-use, 2-minute handoff code bound to the app's
  own PKCE verifier; LifePilot tokens are issued only in the `complete` response body and
  follow the normal session lifecycle (rotating refresh tokens, secure storage).
- Telegram shares no email: accounts may have `email = NULL`. Nothing is invented and no email
  is marked verified. The user can add an email later (verified by code before it is set).
- Linking is explicit (authenticated, password or a sign-in from the last 5 minutes, separate
  link transaction bound to the account). Accounts are never merged: a Telegram identity that
  belongs to another account → `409 identity_in_use`. Unlinking never removes the last method.
- **Configuration-blocked, not verified with real Telegram.** Setup: TELEGRAM_AUTH_SETUP.md.

## 9. Account export and deletion

- **Export** (authenticated): account, profile, session metadata (device label, created,
  last used, revoked), linked providers (provider name and creation date only), own audit
  events (type and time). Excludes password hashes, token hashes, codes and other users' data.
  Local life data (tasks, goals, habits) is on the device and **not** on the server, so the
  export says so explicitly.
- **Deletion:** requires the current password (or a sign-in from the last 5 min for
  passwordless accounts). It revokes all sessions and **hard-deletes** the user, profile,
  sessions, token history, codes and external identities (FK cascades). Security audit
  events are kept for **180 days** with `user_id` set to NULL and no email (anonymised).
  An automated purge is **planned**, not implemented. On the device, deletion signs out and
  shows guest data; the account's local workspace file stays on the device (not shown).
  Removing such files from the device is **planned** (local data management).

## 10. Mobile

- **Secure storage:** `flutter_secure_storage` (Android Keystore-backed encryption; iOS
  Keychain, `first_unlock_this_device`, not synced to iCloud). It stores only the refresh
  token and a minimal cached identity (id, email, display name, verification flag). The
  access token lives in memory only. The secure-storage file is excluded from Android
  backups (`backup_rules.xml`, `data_extraction_rules.xml`), so credentials are never
  restored onto another device.
- **Authenticated client:** a Dio interceptor adds the bearer token. On `401
  token_expired` it performs **one** coordinated (single-flight) refresh and retries only
  idempotent requests (GET/HEAD/PUT/DELETE/OPTIONS) once. A failed refresh never loops;
  a non-idempotent request returns its error and the renewed token is used next time.
- **Offline:** a stored session shows the cached identity with an "offline" badge. Network
  failures never sign the user out or delete data. Only a server answer of
  revoked/expired/replayed ends the session.
- **Workspaces (local data ownership):** the guest workspace is the existing
  `lifepilot.sqlite`. An account workspace is `lifepilot_acct_<random id>.sqlite`; the
  account → file mapping is a non-sensitive preference (`WorkspaceRegistry`). Files are never
  moved, merged or deleted. On the first
  sign-in on a device with guest data, the user chooses **"Use with my account"** (the guest
  workspace becomes that account's local workspace) or **"Keep separate"** (the account
  starts empty and guest data stays for guest use). Signing out switches to the guest
  workspace, so one person's data is never shown to the next. Nothing is uploaded; sync is
  Phase 05.

## 11. Known limitations

See THREAT_MODEL.md §5 and DEVELOPMENT_STATUS.md.

## 12. Operations

- Generate secrets: `python -c "import secrets; print(secrets.token_urlsafe(48))"`; set
  `JWT_SIGNING_KEYS=k1:<secret>`, `JWT_ACTIVE_KID=k1`, `TOKEN_HASH_KEY=<secret>`. The app
  refuses to start without them. Changing `TOKEN_HASH_KEY` invalidates all refresh tokens and
  pending codes (everyone signs in again).
- Run migrations explicitly: `alembic upgrade head`.
- Local email: `EMAIL_TRANSPORT=capture` keeps messages in memory and, with
  `EMAIL_CAPTURE_DIR`, writes `.eml` files (codes are visible there; development only).
