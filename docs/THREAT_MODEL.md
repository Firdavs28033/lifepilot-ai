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
| T23 | Cross-account read/write through sync (IDOR) | Token-derived `user_id` in every query; composite PK/FK | `test_cross_account_data_is_invisible_and_unchangeable`, PostgreSQL FK test |
| T24 | Replayed or duplicated operations | `sync_operations` idempotency under the per-user lock | `test_push_is_idempotent`, `test_concurrent_duplicate_operation_applies_once` |
| T25 | Stale device resurrects deleted data | Tombstones + base-version check; restore only with the tombstone version | `test_delete_propagates_and_stale_update_cannot_resurrect`, mobile scenario C |
| T26 | Pending operations uploaded under another account (shared phone, account switch) | Workspace owner binding; tokens bound to one account; context checks | mobile scenario D, `logout or account switch during a request` |
| T27 | Oversized / malformed sync payloads (DoS, injection) | Batch, body and field limits; strict schemas; per-operation rejection | `test_push_envelope_validation`, `test_push_body_size_limit` |
| T28 | Skipped changes under concurrency (integrity) | Per-user revision lock; cursor = last committed revision | `test_pull_never_skips_changes_under_concurrent_writes` (PostgreSQL) |
| T29 | Deleted account restored by a stale client | Cascading deletion; sessions gone → 401 | scenario E (API, PostgreSQL, mobile) |
| T30 | Lost or rooted device exposes local workspaces | OS sandbox + device encryption only; backup exclusion; local removal | **Residual** (SQLCipher is a release blocker) |
| T31 | Another user's data in AI context | Builder queries only by the token's `user_id` | `test_context_never_contains_another_users_data` |
| T32 | Prompt injection via chat, task titles or notes | Neutralised `<user_data>` envelope (any case/spacing); notes excluded; authorization in code | `test_ai_api` injection tests, `test_ai_eval` injection scenarios |
| T33 | AI performs unauthorized or destructive changes | Allow-listed actions, strict payloads, ownership checks, explicit confirmation | `test_ai_api` action tests, eval `action_schema` |
| T34 | Replay / double execution of a suggestion | Status machine, row lock, deterministic sync operation ids | `test_concurrent_ai_action_confirmation_executes_once` (PostgreSQL) |
| T35 | Stale suggestion overwrites newer data | `base_version` stored; mismatch fails as `stale` | `test_ai_api` stale test |
| T36 | Sensitive inference stored as memory | Memory off by default; sensitive guard; confirmation required | `test_ai_api` sensitive memory, eval `memory_sensitivity` |
| T37 | Cost exhaustion / abuse | Quotas, global budget (prices required in production), rate limit, one in-flight request | `test_ai_api` quota/budget/busy |
| T38 | Provider outage, timeout or malformed output | Normalised errors, bounded retries, schema validation + one repair, deterministic fallback for reviews | adapter tests, `test_ai_api` timeout/repair/fallback |
| T39 | Harmful health, finance or crisis advice | Prompt rules; crisis answered without provider call | eval `crisis`; live `coach_behaviour` **unverified** |
| T40 | Personal content in logs | Logs carry ids, counts, status, latency only | code review; usage events have no content |
| T41 | Consent revoked during use | Checked at request start; revoked categories never loaded | `test_revoked_categories_are_not_sent`, `test_reviews_sent_to_the_ai_exclude_revoked_categories` |
| T42 | Data retained by the AI provider | Minimal context; disclosed in consent; deletion at provider not claimed | **Residual** (provider terms to be reviewed before launch) |
| T43 | A changed or edited suggestion applied in an old version (TOCTOU) | Confirmation names the validated revision; edits create a new revision and clear validation; revalidation right before execution | `test_edited_recommendation_needs_validation_of_the_new_revision`, `test_a_conflict_created_after_validation_stops_execution` |
| T44 | Retried or replayed confirmation applies twice; key reuse across proposals | Row lock, executed proposals returned unchanged, per-user unique idempotency key, deterministic sync operation ids | `test_duplicate_confirmation_executes_once_and_keys_cannot_be_reused`, PostgreSQL concurrency test |
| T45 | Partial execution (goal without milestones) or a batch reporting failures as success | All-or-nothing push per action; per-item batch results | `test_batch_reports_each_operation_and_never_hides_failures`, `test_undo_goal_with_milestones_and_memory` |
| T46 | Undo overwrites newer user changes | Undo only when every entity still has the version recorded at execution; otherwise `undo_conflict`, nothing written | `test_undo_never_overwrites_newer_user_changes` |
| T47 | AI silently rearranges other tasks to fit a suggestion | Overlaps are conflicts with offered free slots; other tasks are never modified | `test_overlap_is_a_conflict_with_alternatives_and_nothing_else_moves` |

### Telegram sign-in (Prompt 006.2)

| # | Threat | Mitigation | Evidence |
|---|--------|------------|----------|
| T48 | Login CSRF / forged callback | Random state, stored hashed, single use, 10-minute expiry | `test_invalid_or_missing_state`, `test_expired_transaction_rejected_at_callback` |
| T49 | Callback or code replay | State consumed before the token exchange; codes are single use at Telegram | `test_callback_replay_is_rejected` |
| T50 | Authorization code interception | PKCE S256 with a server-held verifier; client secret required at the token endpoint | `test_pkce_failure_at_telegram` |
| T51 | Another app intercepts the custom-scheme redirect | Handoff code is single use, 2 minutes, and needs the app's own PKCE verifier; wrong verifier burns it | `test_app_pkce_failure_burns_the_attempt`, `test_handoff_replay_and_wrong_handoff_rejected` |
| T52 | Forged or substituted ID token | JWKS signature, RS256 pinned, `iss`/`aud`/`exp`/`iat`/`sub`/`nonce` checks | `test_invalid_id_tokens_are_rejected`, `test_invalid_signature_and_algorithms_rejected` |
| T53 | Account takeover through linking or matching attributes | No automatic linking; link needs password or recent sign-in and a transaction bound to the account; `identity_in_use` instead of merging; usernames never identities | `test_link_*`, `test_username_is_not_the_identity` |
| T54 | Lock-out by removing the last method | Unlink refused when nothing else remains | `test_unlink_refuses_last_login_method` |
| T55 | Email squatting by email-less accounts | Email set only after the code is verified; taken addresses get a notice | `test_add_email_of_another_account_sends_notice_only` |
| T56 | Tokens or secrets leaking through URLs or logs | No tokens in redirects; secret only in the token request; nothing logged | `test_tokens_never_in_redirects_or_logs` |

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
7. Local workspace files are not encrypted at rest beyond OS/device encryption (release blocker).
8. Tombstoned content stays on the server until the (unscheduled) 90-day purge runs.
9. Background sync is not available; data syncs only while the app is in the foreground.
10. Telegram sign-in is configuration-blocked and unverified with real Telegram; `nonce` is
    optional (undocumented for this flow); the app returns through a custom scheme until a
    verified App Link / Universal Link domain exists.
