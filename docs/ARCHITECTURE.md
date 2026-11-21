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

## 4. Mobile — feature-first Flutter [Implemented foundation]

```
lib/
  app/        MaterialApp.router, GoRouter (AppRoutes)
  core/       config · network · theme · l10n · widgets · app_info
  features/   <feature>/{data, application, presentation}
```

- **State:** Riverpod 2 (`Notifier`, `FutureProvider`). Theme mode and locale are
  `Notifier`s (in-memory in Phase 01; persisted once local storage lands).
- **Routing:** GoRouter, single route in Phase 01.
- **Networking:** `ApiClient` wraps Dio, maps failures to `ApiException(kind, status, code)`.
  No logging interceptor (bodies may contain personal data).
- **Config:** `--dart-define` → `AppEnvironment` (flavor, API base URL; production must be https).
- **Localization:** `gen-l10n` from ARB files (`en` template/fallback, `uz`, `ru`).
- **Offline storage:** Drift/SQLite **[Deferred]** until the first offline feature.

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
