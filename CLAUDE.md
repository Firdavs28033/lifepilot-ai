# CLAUDE.md — LifePilot AI engineering rules

This file is the permanent context for every Claude Code session in this
repository. Read it fully before changing anything. If a request conflicts with
these rules, say so and ask; do not silently deviate.

## 1. Project

LifePilot AI (publisher: FJ Digital, provisional) is a global, privacy-first,
AI-powered personal life operating system. Core cycle:
**PLAN → ACT → TRACK → ANALYZE → IMPROVE**.

Current phase: see `docs/DEVELOPMENT_STATUS.md` (the source of truth for what is
Implemented / Planned / Deferred / Blocked). Roadmap: `docs/ROADMAP.md`.

## 2. Phase boundaries (hard rules)

- Work only on the **current phase**. Do not start the next phase without explicit approval.
- Do not implement future features "while you're there" (auth, users, tasks, goals,
  habits, AI, finance, integrations…) unless the current phase includes them.
- Do not add dependencies for future phases (Celery, pgvector, Drift, LLM SDKs, Nuxt…)
  until the phase that needs them.
- Any architectural change must be proposed and documented (`docs/ARCHITECTURE.md`,
  with trade-offs) **before** it is implemented.

## 3. Repository layout

```
apps/mobile/            Flutter app (feature-first)
apps/web/               Placeholder for future Nuxt/Vue client — keep empty
services/backend/       FastAPI modular monolith
infrastructure/docker/  Infra notes/assets (compose file is at repo root)
docs/                   Product, architecture, security, status docs
.github/workflows/      CI: backend, mobile, infrastructure
docker-compose.yml      Local development stack only
```

## 4. Architecture

### Backend (`services/backend`)
- **Modular monolith.** No microservices. Domains live in `app/modules/<domain>/`
  with `models.py`, `schemas.py`, `service.py`, `router.py`. Modules interact only
  through service functions, never by importing another module's ORM models.
- `app/core` = cross-cutting (settings, logging, errors, middleware).
  `app/infrastructure` = external connections (PostgreSQL, Redis).
  `app/api` = HTTP routers only; no business logic in routers.
- All public endpoints are versioned under `/api/v1`. Health probes live at `/health/*`.
- Async everywhere: async SQLAlchemy 2.x + asyncpg, `redis.asyncio`.
- Every schema change goes through an Alembic migration. Never `create_all()` in app code.
- Errors use the standard body `{"error": {"code", "message", "request_id", "details?"}}`.
  Raise `AppError` subclasses for expected errors; never return internal exception text.
- Settings come only from environment variables via `app.core.config.Settings`.
  Secrets are `SecretStr`. Use `get_app_settings` as the FastAPI dependency.

### Mobile (`apps/mobile`)
- **Feature-first:** `lib/features/<feature>/{domain,data,application,presentation}`;
  shared code in `lib/core`. A feature may use another feature **only through its public
  barrel** `features/<name>/<name>.dart` — never deep imports.
- Material/Cupertino come from `package:material_ui` / `package:cupertino_ui`
  (`package:flutter/material.dart` is deprecated in Flutter ≥ 3.47).
- UI is built from the component library `core/ui/ui.dart` (`Life*` widgets). Add a
  component there instead of duplicating UI in features.
- State: Riverpod (`Notifier`/`AsyncNotifier`/providers). No global singletons.
  "Now" comes from `clockProvider`; preferences from `PreferencesStore` (non-sensitive only).
- Navigation: GoRouter; every path is declared in `core/routing/app_routes.dart` (`AppRoutes`).
- Tasks, goals, milestones and habits (+ records) are stored **on device** in SQLite via
  Drift (`core/data/app_database.dart`). Widgets never touch the database: use the feature
  repositories (`data/*_repository.dart`) through the controllers. Never claim sync or
  backup; neither exists yet.
- Schema changes: bump `schemaVersion`, add an additive step in `_migrateFrom`, run
  `dart run build_runner build`, `dart format .`, `dart run drift_dev make-migrations`, and
  add a migration test. Never drop or reset user data; never seed demo data into the
  user's database.
- Identity (Phase 04): accounts are optional; guest mode must keep working offline. Tokens
  only via `SessionStore` (refresh token, secure storage) and memory (access token); never in
  SharedPreferences, SQLite, logs or URLs. Authenticated calls go through `accountApiProvider`
  (`AuthInterceptor`). Network errors never sign the user out.
- Telegram sign-in (Prompt 006.2): browser OIDC code flow + PKCE through the backend only
  (`TelegramOidcClient`, `IdentityService.telegram_*`, app `BrowserAuth`). Never put the client
  secret or any token in the app or in a URL; never request phone or bot-messaging scopes for
  sign-in; never link accounts automatically. Accounts may have no email (`email` is nullable).
  Real sign-in was verified once on Android via a temporary tunnel (`docs/TELEGRAM_AUTH_SETUP.md`
  §5a); cancel, linking and iOS remain unverified. Never commit the BotFather credentials.
- Local workspaces: one SQLite file per account plus the guest file (`WorkspaceRegistry`,
  `WorkspaceController`). Never move, merge, upload or delete workspace files implicitly.
- Sync (Phase 05): repositories record outbox operations through `SyncStore` **inside the
  same transaction** as the change; never write synced tables elsewhere without that.
  Pulled data is written only by `SyncStore.applyPage`. Guest workspaces record nothing.
  Never upload guest data without the consent screen. Conflicts are never resolved silently.
  Backend life data is written only by `SyncService` (per-user revision lock).
- AI (Phase 06): the app calls only the backend (`AiApi`, `AiCoachService`); it never holds
  AI credentials or calls a provider. AI needs an account and the consent screen; guest data
  never reaches AI. Suggestions change data only after the user taps Apply (confirm endpoint).
  Never simulate AI answers. Never show fabricated data or un-documented scores.
- Motion: durations via `AppMotion.duration(context, …)` (honors reduced motion).
- Networking: only through `ApiClient` (Dio). UI never sees `DioException`.
- Styling: only tokens from `core/theme` (`AppSpacing`, `AppColors`, `StatusColors`,
  `Theme.of(context)`). No raw hex colors or magic paddings in features.
- Every user-visible string goes in `lib/l10n/app_en.arb` **and** `app_uz.arb`,
  `app_ru.arb`. English is the template and fallback. Uzbek uses Latin script.
- Config via `--dart-define` (`AppEnvironment`). Never embed secrets in the app.
- Brand assets: never edit generated icons/splash by hand and never modify
  `assets/branding/lifepilot_icon_source.png`. Regenerate with
  `tool/branding/generate_brand_assets.dart` + `flutter_launcher_icons` +
  `flutter_native_splash` (see `assets/branding/README.md`). Do not change the
  application ID / bundle identifier or signing configuration.

## 5. Testing requirements

- Every change ships with tests. Backend: pytest (`services/backend/tests`).
  Mobile: unit + widget tests (`apps/mobile/test`).
- Unit/API tests must not require running PostgreSQL/Redis; inject fakes.
- Run before claiming done:
  - Backend: `ruff check .` · `ruff format --check .` · `pytest`
  - Mobile: `dart format --output=none --set-exit-if-changed lib test` · `flutter analyze` · `flutter test`
    (after editing Drift tables: `dart run build_runner build` first)
  - Infra: `docker compose config --quiet`
- **Never claim a check passed unless it was actually run in this session.**
  If a tool is unavailable, report the check as *unverified* or *blocked*.

## 6. Security & privacy principles

LifePilot handles highly personal data. Treat every change as security-relevant.

- Privacy by design, data minimization, least privilege.
- No secrets in code, configs, tests, logs or commits. `.env` is git-ignored;
  `.env.example` contains placeholders only.
- Never log request/response bodies, headers, query strings, tokens, passwords,
  connection strings or personal data. Log exception *types*, not messages.
- Health/info endpoints return minimal data — no hosts, versions of infra, or errors.
- Database and Redis are never publicly exposed; host ports bind to `127.0.0.1` only.
- Every user-owned row carries `user_id`; every query is scoped by it. The caller's identity
  comes only from `current_principal` (`app/api/deps.py`), never from request bodies.
- Auth secrets: `JWT_SIGNING_KEYS`, `JWT_ACTIVE_KID`, `TOKEN_HASH_KEY` (env only; the app
  refuses to start without them). Store refresh tokens and one-time codes only as keyed
  hashes; never log tokens, codes, passwords or email addresses.
- Do not report SMTP delivery or Google/Apple sign-in as working until verified with real
  provider configuration (see `docs/EXTERNAL_IDENTITY_SETUP.md`).
- Future: account deletion + data export are mandatory capabilities; integrations
  require explicit consent; no hidden monitoring.
- No personal data is sent to any AI provider without explicit user permission and a
  documented processing policy. See `docs/SECURITY.md` and `docs/AI_ARCHITECTURE.md`.
- Do not claim compliance (GDPR, SOC 2, etc.) without evidence.

## 7. AI principles (for future phases)

- Provider-independent gateway; no vendor SDK calls from domain code.
- Statistics are computed deterministically by the backend; LLMs only interpret them.
- Distinguish verified / user-reported / inferred / unknown activity; never present
  assumptions as facts.
- AI never changes important user data without user confirmation.
- AI memory is user-visible, editable and deletable.

## 8. Workflow rules

- Never delete existing user files. Prefer additive, reversible changes.
- Do not push to GitHub, open PRs or publish anything without explicit approval.
- Keep `docs/DEVELOPMENT_STATUS.md` current at the end of each work session.
- Pin dependency versions; record changes in `docs/DEVELOPMENT_STATUS.md`.
- Keep it simple: no speculative abstractions, no unused code.

## 9. AI engine rules (Phase 06)

- Backend AI lives in `app/modules/intelligence`. Domain code uses only the gateway
  (`AIProvider`, `AIRequest`, `ProviderError`); vendor SDKs only in `providers/`.
- Every number comes from `analytics.py`; models only interpret snapshots. Unknown is `None`,
  never 0; provenance labels (`user_reported`, `inferred`, never `verified` without a source).
- Personal context only through `PersonalContextBuilder` (caller's `user_id`, permitted
  categories, bounded, no task notes). User content goes inside `safety.user_data(...)`.
- Model output can only create proposals (`ActionService.propose`); execution only through
  `ActionService.confirm` → `SyncService.push`. Never add delete/security actions to the allow-list.
- Check `UsageGuard` before every provider call and record every call. Never log prompts,
  replies, memories or keys. AI config only via `AI_*` env vars; `fake` provider is test-only.
- Real AI stays "unverified" until the live evaluation (`docs/AI_EVALUATION.md` §3) has run
  with explicit approval and a spending cap. Never make paid calls without that approval.
- Add evaluation scenarios to `tests/eval/ai_scenarios.json` when changing safety, planning or
  action rules.
