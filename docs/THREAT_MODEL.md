# Threat Model: Identity & Authentication (Phase 04)

Method: asset → actor → threat (STRIDE + OWASP API Top 10 2023 / MASVS) → mitigation → test.

## 1. Assets

| Asset | Where |
|-------|-------|
| Passwords | Never stored; Argon2id hashes in `users.password_hash` |
| Refresh tokens | Device secure storage (raw); server stores HMAC only |
| Access tokens | Device memory; 15 min |
| One-time codes (verify, reset) | User's mailbox; server stores HMAC only |
| Account data (email, profile) | PostgreSQL |
| Local life data (tasks, goals, habits) | Device SQLite (per workspace); not on the server |
| Signing / hashing keys | Environment (`JWT_SIGNING_KEYS`, `TOKEN_HASH_KEY`) |

## 2. Actors

Anonymous internet client · credential-stuffing bot · authenticated user attacking other
accounts (BOLA/IDOR) · thief with a stolen refresh token · malicious app on the same Android
device · another person using the same phone · attacker with a database dump · insider with
log access.

## 3. Threats and mitigations

| # | Threat | Mitigation | Verified by |
|---|--------|-----------|-------------|
| T1 | Credential stuffing / brute force on login | Per-IP and per-account rate limits (fixed window, temporary only, so no permanent lockout DoS); Argon2id cost | `test_rate_limits_*` |
| T2 | Account enumeration | Generic 202 for register/resend/forgot; identical login error; dummy hash for unknown emails | `test_register_duplicate_is_generic`, `test_login_unknown_and_wrong_same_error` |
| T3 | Weak / huge passwords | 10–256 chars, byte cap before hashing; Pydantic validation | `test_password_policy` |
| T4 | Stolen database dump | Argon2id hashes; HMAC-keyed refresh/code hashes (dump alone insufficient) | `test_hashes_not_plaintext` |
| T5 | Forged / tampered access token | Signature + pinned `HS256` + `iss`/`aud`/`exp`/`nbf`/`sub`/`sid`/`typ` required; `none` rejected; unknown `kid` rejected | `test_access_token_*` |
| T6 | Stolen refresh token | Rotation on every use; replay of a rotated token revokes the family; 30-day absolute expiry; logout/logout-all | `test_refresh_replay_revokes_family` |
| T7 | Refresh race (two tabs/requests) | Row lock + 20 s grace → `409`, no revocation; mobile single-flight | `test_concurrent_refresh_*` (SQLite + PostgreSQL) |
| T8 | BOLA / IDOR on sessions or profile | User id only from verified token; every query scoped by it; foreign ids → 404 | `test_cross_account_*` |
| T9 | Mass assignment | Request schemas with `extra="forbid"`; only whitelisted profile fields | `test_patch_me_rejects_extra_fields` |
| T10 | Revoked session still usable | Access token checks session + user status on every request | `test_logout_invalidates_access_token` |
| T11 | Code guessing (verify/reset) | ~40-bit codes, 5 attempts per code, 30 min expiry, single use, rate limits | `test_reset_code_*`, `test_verify_code_*` |
| T12 | Email link / deep-link interception | Codes typed into the app; no tokens in URLs | design |
| T13 | Forwarded-IP spoofing to bypass limits | `X-Forwarded-For` honoured only from `TRUSTED_PROXIES` | `test_client_ip_*` |
| T14 | Secrets in logs | No body/header logging (Phase 01); auth code never logs tokens, codes or emails; audit events store type + ids only | `test_audit_events_contain_no_secrets` |
| T15 | Account takeover through external identity email | No automatic linking by email (`409 account_link_required`) | `test_external_login_does_not_autolink` |
| T16 | Forged external ID token | JWKS signature, `iss`, `aud`, `exp`, `nonce` checks | `test_external_token_*` (local keys) |
| T17 | Token theft on device / backups | Keystore/Keychain secure storage; access token in memory; secure prefs excluded from Android backup; nothing in SharedPreferences/SQLite | `account_controller_test.dart`, `core/auth_test.dart` + backup-rules config review |
| T18 | Malicious app on same device | Tokens in app-private secure storage; no deep links carrying secrets | design |
| T19 | Shared phone: next user sees previous user's data | Per-account local workspaces; sign-out switches to guest workspace; explicit choice at first sign-in | `account_flow_test.dart` (workspace isolation), `account_controller_test.dart` |
| T20 | Cleartext traffic | Release builds keep Android's HTTPS-only default (cleartext only in the debug manifest); production config requires https base URL | Phase 01 tests + review |
| T21 | Deletion without user intent | Password (or a sign-in in the last 5 min) required; session revocation | `test_delete_account_*` |
| T22 | Cross-site use of the API | Bearer tokens (no cookies), so CSRF does not apply; CORS off by default, explicit allowlist only | config |

## 4. Out of scope this phase

Admin endpoints (none exist), MFA, WebAuthn, device attestation, certificate pinning, server
sync of life data, abuse detection beyond rate limits.

## 5. Residual risks / known limitations

1. HS256 means every API instance holding the key can mint tokens; move to asymmetric keys
   (EdDSA) when more services verify tokens.
2. The in-memory limiter is per process (tests and single-instance dev only); deployments must
   use Redis.
3. Audit-event retention purge (180 days) is documented but not automated.
4. SMTP delivery and Google/Apple sign-in are untested against real providers
   (configuration-blocked).
5. A rooted or compromised device can read secure storage; no attestation.
6. Offline identity display cannot detect a server-side revocation until the next online call.
7. Local workspace files are not encrypted at rest beyond OS/device encryption.
