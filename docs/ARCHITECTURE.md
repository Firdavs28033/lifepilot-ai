# Architecture

Legend: **[Implemented]** exists and is tested in Phase 01 · **[Planned]** designed,
not built · **[Deferred]** intentionally postponed.

## 1. System overview

```
┌──────────────┐    HTTPS/JSON     ┌───────────────────────────────┐
│ Flutter app  │ ───────────────▶  │ FastAPI modular monolith      │
│ (iOS/Android)│   /api/v1, /health│  core · api · modules · infra │
└──────────────┘                   └──────┬───────────────┬────────┘
┌──────────────┐                          │               │
│ Web (Nuxt)   │ [Deferred]        ┌──────▼─────┐   ┌─────▼─────┐
└──────────────┘                   │ PostgreSQL │   │  Redis    │
                                   └────────────┘   └───────────┘
                     [Planned] Celery workers · LLM gateway · pgvector
```

## 2. Monorepo [Implemented]

One repository, independent build/test per app. CI workflows are path-filtered so
backend, mobile and infrastructure checks run only when relevant files change.

## 3. Backend — modular monolith [Implemented foundation]

**Why a modular monolith:** one deployable unit is simpler to operate, test and secure
at this stage; strict module boundaries keep the option to extract services later
without paying the distributed-systems cost now.

```
app/
  core/            settings, logging, errors, request context      [Implemented]
  infrastructure/  database (async SQLAlchemy), cache (Redis)      [Implemented]
  api/             health probes, /api/v1 routers                  [Implemented]
  modules/         one package per domain                          [Planned]
```

Planned modules: `identity` (users, sessions), `planner`, `tasks`, `goals`, `habits`,
`journal`, `focus`, `analytics`, `ai` (gateway, memory), `billing`, `integrations`,
`privacy` (export/deletion).

Rules:
- Routers are thin; business logic in `service.py`; persistence via SQLAlchemy models.
- Modules call each other's **services**, never each other's models or tables.
- All DB access is async; sessions are request-scoped.
- Schema changes only via Alembic.

### Request pipeline [Implemented]
1. `RequestContextMiddleware` (pure ASGI): assigns/validates `X-Request-ID`, logs one
   privacy-safe line per request, converts unhandled exceptions into a standard 500.
2. Optional `CORSMiddleware` (only when `CORS_ORIGINS` is set).
3. Exception handlers map `AppError`, HTTP errors and validation errors to the standard body.

### Health [Implemented]
- `GET /health/live` → `{"status":"ok"}`. Touches no dependency.
- `GET /health/ready` → runs PostgreSQL `SELECT 1` and Redis `PING` **concurrently**,
  each bounded by `READINESS_TIMEOUT_SECONDS` (default 2 s, max 10 s). 200 `ready` or
  503 `not_ready` with per-check `ok|unavailable`. No error details are exposed.
- `GET /api/v1/info` → `{name, version, api_version}`.

### Configuration [Implemented]
Environment variables → `pydantic-settings`. Secrets are `SecretStr`. OpenAPI/docs
disabled when `APP_ENV=production`.

### Logging [Implemented]
`structlog` → stdlib. Console renderer in development, JSON with `LOG_JSON=true`.
Uvicorn access logs are disabled (they include query strings); our own request log
replaces them.

## 4. Mobile — feature-first Flutter [Implemented: Phase 01 foundation + Phase 02 UI]

```
lib/
  app/        MaterialApp.router, GoRouter (AppRoutes), app shell (bottom nav / rail)
  core/       config · network · theme · l10n · preferences · time · ui (component library)
  features/   <feature>/{domain, data, application, presentation} + <feature>.dart (public API)
```

Features (Phase 02): `onboarding`, `today`, `planner`, `goals`, `habits`, `coach`,
`insights`, `profile`, `notifications`, `foundation` (Phase 01 system-status screen).

- **Layers:** `domain` = typed immutable models + pure rules (no widgets; only
  `flutter/foundation` for `@immutable`);
  `data` = repositories; `application` = Riverpod `Notifier`s / providers;
  `presentation` = widgets only (no business logic).
- **Feature boundaries:** a feature may import another feature **only through its public
  barrel** `features/<name>/<name>.dart` (e.g. Today reads `planner.dart`, `habits.dart`).
  Deep imports into another feature's folders are not allowed.
- **State:** Riverpod 2 `Notifier`s. Theme, locale and app preferences persist through
  `PreferencesStore` (`shared_preferences`). Time comes from `clockProvider`, so greetings,
  "today" and streaks are testable.
- **Routing:** GoRouter. Five tabs in a `StatefulShellRoute.indexedStack` (Today, Planner,
  AI Coach, Insights, Profile), so each tab keeps its scroll/navigation state. Detail and
  form screens are top-level routes pushed over the shell. Every path is in `AppRoutes`.
  A redirect sends first launches to `/onboarding`. Back on a non-Today tab returns to Today.
- **Local persistence (Phase 03):** tasks, goals (+ milestones) and habits (+ records)
  are stored in SQLite through Drift (`core/data/app_database.dart`). Each feature owns a
  repository interface (`data/*_repository.dart`) with a Drift implementation; widgets
  never touch the database.
  - *Read path:* `main()` opens the database and preloads a snapshot, so the first frame
    shows real data; each controller then subscribes to its repository's `watchAll()`
    stream, so the database is the single source of truth.
  - *Write path:* controllers apply a change to their state immediately (responsive UI)
    and persist it in one transaction. If the write fails, the controller reloads from the
    database (undoing the optimistic change) and reports a `DataError`, which the shell shows
    as a snackbar. Nothing is dropped silently.
  - *Offline:* no network or account is involved in any local operation.
  - *Sync-ready:* UUID primary keys, UTC `updated_at` on every row, floating local dates.
    Cloud sync is **not** implemented (see DATABASE_SCHEMA.md, Future synchronization).
- **AI:** `AiCoachService` interface; the only Phase 02 binding is
  `UnavailableAiCoachService`, which makes no network calls and always reports
  "not available yet". No AI provider SDK is present.
- **Networking:** `ApiClient` wraps Dio, maps failures to `ApiException(kind, status, code)`.
  No logging interceptor (bodies may contain personal data). Only the Phase 01 status screen
  calls the backend.
- **Config:** `--dart-define` → `AppEnvironment` (flavor, API base URL; production must be https).
- **Localization:** `gen-l10n` from ARB files (`en` template/fallback, `uz`, `ru`); dates,
  numbers and times are formatted with the active locale and the 12/24-hour preference.
- **Offline storage:** Drift/SQLite **[Implemented, Phase 03]**.

## 5. Infrastructure [Implemented for local dev]

Docker Compose: `backend`, `postgres:16.6-alpine`, `redis:7.4-alpine` on a private bridge
network, health checks on all three, persistent volumes for data, loopback-only host ports.
Production deployment topology **[Deferred]**.

## 6. Decisions log

| # | Decision | Rationale | Trade-off |
|---|----------|-----------|-----------|
| 1 | Modular monolith | Simplicity, one deploy, strong boundaries | Must enforce boundaries by convention/review |
| 2 | `structlog` for structured logging | Mature, stdlib-compatible, JSON output | One extra dependency |
| 3 | Readiness checks injectable via `app.state.readiness_checks` | Tests run without DB/Redis | Slight indirection |
| 4 | Pure ASGI middleware for request context | Avoids `BaseHTTPMiddleware` overhead/edge cases; keeps request id on 500s | Lower-level code |
| 5 | Compose file at repo root (spec) + notes in `infrastructure/docker/` | Matches requested layout; `docker compose` works from root | Infra assets split across two places |
| 6 | Riverpod 2.x (not 3.x) | Stable, widely documented API | Will need a migration later |
| 7 | Generated l10n output in `lib/l10n/generated/` (git-ignored) | No generated code in VCS | `flutter gen-l10n` required before analyze/test (CI does it) |
| 8 | `package_info_plus` for app version | Reads the real platform version | Plugin dependency; overridden in tests |
| 9 | Host ports bound to `127.0.0.1` for Postgres/Redis | Lets local tools connect without public exposure | Remove if host tools are not needed |
| 10 | Phase 02 redefined as "Premium UI/UX & mobile foundation" (user instruction, 2026-11-21); former Phase 02+ shift by one | UI-first lets product flows be validated before backend domains exist | Identity/security work starts one phase later |
| 11 | `StatefulShellRoute.indexedStack` with 5 branches; details/forms as root-level routes | Per-tab state preservation, deep-link-ready flat paths, no nested-navigator complexity | Detail screens cover the bottom bar |
| 12 | `shared_preferences` for non-sensitive preferences only | Official Flutter plugin, tiny, enough for theme/locale/onboarding flags | Not for user content or secrets (unencrypted) |
| 13 | In-memory prototype repositories for tasks/goals/habits | Honest prototype scope: no implied persistence or sync, no personal data written to disk | Data is lost on restart; documented in UI |
| 14 | Cross-feature access only via public barrel files | Keeps "no feature internals" rule enforceable while Today/Insights aggregate data | Barrels must be kept small |
| 15 | Hand-built chart widgets (bars, ring, distribution bar) | Phase 02 needs a few simple charts; avoids a chart dependency | Fewer chart types than a library |
| 16 | Platform system fonts (Roboto / SF Pro) | Full Latin + Cyrillic + Uzbek Latin (Oʻ, gʻ) coverage, zero bundle size, no font download | Brand typeface deferred |
| 17 | Light-theme `primary` = `#4F46E5`; `#6366F1` used for accents | White text on `#6366F1` is ~4.4:1 (below AA 4.5:1); `#4F46E5` gives ~6.3:1 | Brand indigo appears slightly deeper on buttons |
| 18 | Insights computed on device from prototype data with documented formulas; no composite "Life Score" | Deterministic, explainable numbers only | Less "impressive" dashboard |
| 19 | `NavigationRail` at width ≥ 840 dp, `NavigationBar` below | Usable on tablets / landscape without a separate layout tree | Two navigation widgets to maintain |
| 20 | `LifeSegmentedControl` replaces Material `SegmentedButton` (Phase 02.1) | `SegmentedButton` sizes every segment to the widest label and overflowed with Russian/Uzbek at 200% text; the custom control wraps labels and keeps 48 dp targets | One more component to maintain |
| 21 | AI Coach composer disabled while AI is unavailable (Phase 06: signed out, not configured, no consent, offline) | Inputs that cannot be handled must not look functional | No local "draft" messages before the AI phase |
| 22 | ARB placeholders listed in reading order | gen-l10n orders method parameters by metadata; alphabetical order had swapped start/end times and trend counts | Order must be preserved when editing ARB metadata (test guards it) |
| 23 | Phase 03 redefined as "Offline-first persistence" (user instruction, 2026-11-21); Identity & Security moves to Phase 04 | Make the app useful without an account before adding identity | Account features come later |
| 24 | Drift on SQLite (`drift_flutter`, `sqlite3` build hooks) | Type-safe queries, reactive streams, testable migrations, runs in `flutter test` | Code generation (`build_runner`); generated file is committed |
| 25 | Optimistic controller state + transactional repository writes + database stream as source of truth | Keeps the synchronous controller/UI API from Phase 02; instant feedback; no lost writes | On failure the UI briefly shows the change before rollback |
| 26 | Floating local dates/times, UTC instants | Planner semantics across time zones; unambiguous ordering for sync | Converting to an absolute instant needs the user's zone (later) |
| 27 | Database in the application-support directory; no encryption yet | Private app storage; no extra native crypto dependency now | Data at rest relies on the OS sandbox and device encryption; SQLCipher to be evaluated with Phase 04 security |
| 28 | Phase 04 identity module `app/modules/identity` (models, schemas, service, router, external) + `app/api/deps.py` principal | Modular monolith rule: business rules in the service, HTTP in the router; other modules will use `current_principal` / service functions only | Module routers import `app.api.deps` |
| 29 | HS256 JWT access tokens (15 min, `kid` rotation) + DB lookup of session and user on every request | Immediate revocation and account-status enforcement; single service so a shared secret is acceptable | One indexed lookup per request; move to EdDSA when other services verify tokens |
| 30 | Opaque refresh tokens, HMAC-SHA256 at rest, one `auth_sessions` row per family, rotated hashes in history, `SELECT … FOR UPDATE` | Replay detection without storing raw tokens; row lock serialises concurrent refreshes | 20 s grace window answers `409` instead of revoking (documented trade-off) |
| 31 | One-time codes typed into the app (no email links/deep links) | No link interception by other apps; tokens never in URLs | User types 8 characters |
| 32 | Fixed-window rate limits in Redis (in-memory only for tests) keyed by hashed subjects | Simple, temporary (no lockout DoS), no raw emails/IPs in Redis | Bursts at window edges; acceptable for auth endpoints |
| 33 | `EmailService` interface with capture / SMTP / disabled transports | Provider independence; dev/test without sending mail; production refuses capture | Real SMTP untested this phase |
| 34 | External identity as `IdentityProvider.verify(id_token, nonce)`; registered only when client IDs are configured | No fake success; no vendor SDK in domain code; no auto-link by email | Linking flow deferred |
| 35 | Mobile: refresh token in `flutter_secure_storage` (excluded from backups), access token in memory, `AuthInterceptor` with single-flight refresh in `AccountController` | Platform-protected credentials; no refresh storms; network failures never sign out | Restored sessions start "offline" until the first refresh |
| 36 | Per-account local workspaces (one SQLite file each); `WorkspaceController` swaps the database and preloaded snapshot; repositories/controllers rebuild through `ref.watch` | Shared-phone privacy (T19) without moving or merging files; nothing uploaded before sync exists | An account's local file stays on the device after deletion/sign-out (not shown); cleanup UI planned |
| 37 | Identity profile fields only in `user_profiles` (deviation from the prompt) | One source of truth for display name, language, time zone | One join for `/users/me` |
| 38 | Incremental push/pull with a per-user revision counter locked per push (Phase 05, SYNC_PROTOCOL.md) | Server-controlled ordering independent of device clocks; the lock makes "cursor = last revision" skip-free | One writer per user at a time (fine for personal data) |
| 39 | Optimistic concurrency with `base_version`; explicit conflicts, identical edits auto-merge | No silent last-write-wins; no lost edits | The user resolves real conflicts |
| 40 | Tombstones + tombstone versions on the device; 90-day retention with a cursor floor → full resync | Deletions propagate and are never resurrected by stale devices | Deleted content is kept on the server until purge |
| 41 | Composite keys `(user_id, id)` and same-owner composite foreign keys | Offline-created ids never collide across accounts; cross-account parents are impossible at the database level | Slightly wider indexes |
| 42 | Deterministic habit-record ids (uuid5 of habit + day) | One record per habit/day everywhere; no double counting in analytics | Existing local ids were rewritten in schema v2 (no data lost) |
| 43 | Durable SQLite outbox written in the repository transaction; snapshot coalescing of unsent operations; one operation per entity per batch | Atomic change + operation; survives restarts; chained edits never conflict with themselves | Full snapshots instead of field patches |
| 44 | Sync domain modules talk to the sync service through `EntityHandler`s | Keeps the modular-monolith rule (no cross-module ORM imports) | One indirection |
| 45 | Guest data only via explicit, copied, idempotent import; Phase 04 "use with my account" re-assignment removed | Never upload guest data automatically; source data preserved | One more step for users who want their guest data in the account |
| 46 | Engine sends a token bound to the workspace's account and checks context after every await | Pending operations can never be uploaded under another account | Runs are cancelled on account switch (resumed at next sign-in) |
| 47 | Phase 06 intelligence module behind a provider-independent gateway; one real adapter (official Anthropic SDK) + scripted fake for tests | No vendor lock-in in domain code; tests need no network or key | OpenAI/Gemini/local adapters not written yet |
| 48 | Deterministic analytics in application code; models receive snapshots and only explain them | Numbers are reproducible, testable and identical to the app's Insights (shared fixture) | Reviews are less "creative" than free generation |
| 49 | AI output → proposals → explicit confirmation → execution through `SyncService.push` | AI changes get revisions, conflict checks and multi-device delivery like any edit; no second write path | One extra tap per change |
| 50 | Structured JSON output with strict schemas and one repair attempt | Typed, length-limited results; malformed output never reaches users | Slightly higher latency/cost on repairs |
| 51 | Consent per data category, checked at request start; memory off by default | Data minimisation and user control | A request already sent completes after revocation |
| 52 | Quotas + global daily budget + one in-flight request per user, all before the provider call | Bounded spend and abuse resistance | In-flight check is per process |
| 53 | Reviews on demand, deduplicated by snapshot hash; no scheduler | No spend on unopened reviews; no worker infrastructure yet | No automatic morning/evening reviews or notifications |
| 54 | Non-streaming chat; "Stop" ignores a late reply | Simpler, fully validated output | No incremental text; stopped requests still count |
| 55 | Telegram sign-in (Prompt 006.2): backend-managed OIDC Authorization Code + PKCE S256 in the system browser (Custom Tabs / ASWebAuthenticationSession via `flutter_web_auth_2`), not the native Telegram SDKs | Only flow with a documented server-side token exchange; client secret stays on the backend; no Flutter plugin exists for the native SDKs | One browser hop; needs a public HTTPS callback |
| 56 | Short-lived `external_auth_transactions` rows (hashed state and handoff code, app PKCE challenge); Telegram PKCE verifier and nonce derived by HMAC from the transaction id, never stored | Single-use state and handoff, replay-proof, testable without Redis; a stolen redirect is useless without the app's verifier | One table and a cleanup on each start |
| 57 | The callback returns to the app with a single-use handoff code (2 min) bound to the app's own PKCE verifier; LifePilot tokens only in the `complete` response body | Tokens never appear in URLs; a custom-scheme interceptor cannot finish the sign-in | Custom scheme by default (App Links/Universal Links need a verified domain) |
| 58 | Email-less accounts: `users.email` nullable (migration 0005); an email is added later only after its code is verified (`pending_email`) | Telegram shares no email; nothing invented; no address squatting | Code paths handle a missing email |
| 59 | Explicit linking only (authenticated, recent authentication, separate link transaction); generic unlink refuses removing the last sign-in method | No automatic linking by name, username, phone or email | Users with several methods must link them one by one |
