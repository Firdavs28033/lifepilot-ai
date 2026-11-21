# Development Status

_Last updated: 2026-11-21 — Phase 01 (Project Foundation)_

Legend: **Implemented** (built, and verified where stated) · **Planned** · **Deferred** ·
**Blocked** (cannot proceed or cannot be verified in the current environment).

## Phase 01 summary

**Status: Complete, pending acceptance.** The backend runs in Docker against real PostgreSQL and
Redis, the mobile app passes format, analyze and tests, and an Android debug APK builds. Open
items: iOS cannot be built on Windows, and the app has not been run interactively on an emulator.
Nothing has been committed or pushed.

Project path: `C:\dev\lifepilot`. Git was re-initialized after the move (there were no commits,
so no history was lost); `core.longpaths=true` is set locally.

## Environment (verified 2026-11-21, Windows 10 Pro 22H2, build 19045)

| Tool | Result |
|------|--------|
| Git | 2.56.0 ✔ |
| Python | 3.11.9 ✔ |
| Flutter / Dart | 3.50.1 stable / 3.14.0 ✔ (`C:\src\flutter`) |
| Android toolchain | SDK 36.0.0, platforms 34/36/37, build-tools 36.0.0, NDK 28.2.13676358 (installed this session), licenses accepted ✔ |
| Java (Android Studio JBR) | OpenJDK 25.0.4 ✔ |
| Docker | Engine 29.9.3 (Docker Desktop 4.99.0, Linux engine) ✔ |
| Docker Compose | v5.7.0 ✔ |
| Visual Studio | Not installed — Windows desktop is out of scope |
| Xcode | N/A — iOS cannot be built on Windows |

Note: Docker Desktop's `bin` folder is on the user `PATH`, but shells started before the
install don't see it until they are restarted.

## Acceptance criteria

| Criterion | Status | Evidence |
|-----------|--------|----------|
| Repository structure established | ✔ Passed | Tree verified at `C:\dev\lifepilot` |
| Flutter application builds (Android) | ✔ Passed | `flutter build apk --debug` → `build/app/outputs/flutter-apk/app-debug.apk`; manifest checked with `apkanalyzer` |
| Flutter application builds (iOS) | ⛔ Blocked | Needs macOS + Xcode; `ios/` generated but never built |
| Flutter app runs on emulator/device | ◐ Unverified | Not launched interactively; foundation screen covered by widget tests |
| FastAPI backend starts | ✔ Passed | Container `healthy`; uvicorn serving on `127.0.0.1:8000` |
| PostgreSQL configuration functional | ✔ Passed | `/health/ready` → `database: ok`; `alembic current` connects (exit 0) |
| Redis configuration functional | ✔ Passed | `/health/ready` → `redis: ok`; stopping Redis → 503 `redis: unavailable` |
| Docker Compose configuration validated | ✔ Passed | `docker compose config --quiet` exit 0; `up --build --wait` all healthy |
| Health endpoints tested | ✔ Passed | pytest (fakes) + live smoke test against real services |
| Light and dark themes work | ✔ Passed | Widget tests: explicit light/dark switch + system brightness |
| Localization foundation works | ✔ Passed | Widget tests: en → ru → uz switch, unsupported locale → English |
| Required documentation exists | ✔ Passed | `docs/*.md`, `CLAUDE.md`, READMEs |
| No known critical errors remain | ✔ Passed | All checks below green |
| Tests executed and results reported | ✔ Passed | Backend 26/26, mobile 26/26 |

## Feature status

### Backend
| Item | Status |
|------|--------|
| FastAPI app factory, lifespan, versioned routing (`/api/v1`) | Implemented ✔ |
| Environment settings (`pydantic-settings`, `SecretStr`) | Implemented ✔ |
| Structured logging (structlog; console / JSON) | Implemented ✔ |
| Request ID + privacy-safe request log | Implemented ✔ (live logs: no bodies, headers, secrets) |
| Standard error format + centralized handlers | Implemented ✔ (404/405 verified live) |
| `GET /health/live` | Implemented ✔ |
| `GET /health/ready` (DB + Redis, concurrent, bounded timeout) | Implemented ✔ (real services) |
| `GET /api/v1/info` | Implemented ✔ |
| Async SQLAlchemy engine/session factory, `Base` naming convention | Implemented ✔ |
| Alembic async env (no revisions) | Implemented ✔ |
| Redis client | Implemented ✔ |
| Authentication, users, domain models | Planned (Phase 02+) |
| Celery, pgvector, LLM gateway | Deferred |

### Mobile
| Item | Status |
|------|--------|
| Entry point + `ProviderScope` | Implemented ✔ |
| GoRouter config | Implemented ✔ |
| Light / dark / system themes, color/typography/spacing tokens | Implemented ✔ |
| Environment config via `--dart-define` | Implemented ✔ |
| `ApiClient` (Dio) + `ApiException` | Implemented ✔ |
| Localization en / uz / ru, English fallback | Implemented ✔ |
| `LoadingView`, `ErrorView`, `ResponsiveBody` | Implemented ✔ |
| Foundation screen (name, version, backend status, theme, language) | Implemented ✔ |
| Platform folders | Implemented ✔ android (debug APK builds) · ios (generated; build blocked on Windows) |
| Persisting theme/locale choice | Planned (with local storage) |
| Drift / offline storage | Deferred |

### Infrastructure / CI
| Item | Status |
|------|--------|
| `docker-compose.yml` (backend, postgres, redis, healthchecks, volumes, private network, loopback ports) | Implemented ✔ (run locally) |
| Backend Dockerfile (non-root) | Implemented ✔ (built; runs as `uid=999(app)`) |
| CI: backend (ruff lint, ruff format, pytest) | Implemented (not yet run on GitHub) |
| CI: mobile (format, analyze, test; Flutter pinned 3.50.1) | Implemented (not yet run on GitHub) |
| CI: infrastructure (compose config, loopback check, stack smoke test) | Implemented (not yet run on GitHub) |
| Web app | Deferred (placeholder README) |

## Checks executed (2026-11-21, this session, at `C:\dev\lifepilot`)

| Command | Result |
|---------|--------|
| `flutter doctor -v` | ✔ Flutter, Android toolchain, network OK (Visual Studio missing — out of scope) |
| `l10n.yaml` `format: true` | ✔ generated l10n is formatted, so the `lib` format check stays clean |
| `flutter create . --platforms android,ios` | ✔ 70 files written; checksums show `lib/`, `test/`, `pubspec.yaml` unchanged; `analysis_options.yaml` gained an `exclude` for build/platform dirs |
| `flutter pub get` | ✔ |
| `flutter gen-l10n` | ✔ en / ru / uz generated |
| `dart format --output=none --set-exit-if-changed lib test` | ✔ 0 changed (after one formatting pass on 6 files: whitespace only) |
| `flutter analyze` | ✔ No issues found |
| `flutter test` | ✔ **26 passed** |
| `flutter build apk --debug` | ✔ Built `app-debug.apk` (first attempt failed: NDK missing; AGP's auto-install via the deprecated `sdkmanager` shim couldn't resolve `ndk;…`. Installed with `android sdk install ndk/28.2.13676358`; Gradle also installed SDK Platforms 34 and 36) |
| APK manifest (`apkanalyzer`) | ✔ `ai.lifepilot.lifepilot`, label "LifePilot AI", minSdk 24, targetSdk 36, permissions: INTERNET only (+ Android's internal receiver permission), cleartext on (debug build) |
| `ruff check .` (backend) | ✔ All checks passed |
| `ruff format --check .` (backend) | ✔ 24 files already formatted |
| `pytest` (backend, venv at `services/backend/.venv`, Python 3.11.9) | ✔ **26 passed**, 1 third-party DeprecationWarning (starlette TestClient / anyio) |
| `docker compose config --quiet` | ✔ exit 0; ports `127.0.0.1:8000/5432/6379` only |
| `docker compose up --build --wait` | ✔ backend, postgres, redis all `healthy` |
| `GET /health/live` | ✔ 200 `{"status":"ok"}` |
| `GET /health/ready` | ✔ 200 `database: ok, redis: ok`; Redis stopped → 503 `redis: unavailable`, live stays 200; recovers to 200 |
| `GET /api/v1/info` | ✔ 200 `{"name":"LifePilot AI","version":"0.1.0","api_version":"v1"}` |
| Unknown route / wrong method | ✔ 404 `not_found` / 405 `method_not_allowed`, standard body with `request_id` |
| `X-Request-ID` propagation | ✔ generated when absent; client value echoed |
| `alembic current` (in container) | ✔ exit 0 (connects; no revisions) |
| Redis without password | ✔ rejected (`NOAUTH`) |
| Backend logs scanned for secrets | ✔ 0 occurrences of either password, no connection strings |

## Changes made while closing Phase 01

- **Git:** re-initialized at `C:\dev\lifepilot` (the app's move doesn't copy `.git`; there were no commits).
- **Mobile platform folders:** generated `android/` and `ios/` (org `ai.lifepilot`).
  - Android main manifest: `INTERNET` permission (release builds need it to reach the API); label "LifePilot AI".
  - Android **debug** manifest only: `usesCleartextTraffic="true"` so the emulator can reach `http://10.0.2.2:8000`. Release stays HTTPS-only.
  - iOS `CFBundleDisplayName` → "LifePilot AI".
- **Material decoupling (Flutter ≥ 3.47):** `package:flutter/material.dart` and the
  `flutter_localizations` Cupertino delegate are deprecated, which made `flutter analyze` fail.
  Added `material_ui` and `cupertino_ui` (the official Flutter 3.50 app template depends on
  `material_ui`) and switched imports. Widget code is unchanged.
- **SDK floor:** `pubspec.yaml` now requires Dart ^3.13.0 / Flutter >= 3.47.0, which is what
  `material_ui` / `cupertino_ui` require.
- **Formatting:** `dart format` applied to 6 files (whitespace only); `l10n.yaml` sets `format: true`.
- **Test fix:** split "degraded and unreachable" widget test in two. Re-pumping the same
  `ProviderScope` keeps the resolved `FutureProvider` value, so the second state never rendered.
  This was a test bug, not an app bug.
- **CI:** mobile workflow pins `flutter-version: 3.50.1`.
- **Local env:** `.env` created from `.env.example` with two 256-bit `secrets.token_urlsafe`
  passwords (git-ignored; values never printed). Backend venv at `services/backend/.venv` (git-ignored).

## Dependency versions

**Backend (pinned):** fastapi 0.115.6 (starlette 0.41.3) · uvicorn[standard] 0.32.1 ·
sqlalchemy[asyncio] 2.0.36 · asyncpg 0.30.0 · alembic 1.14.0 · pydantic 2.10.4 ·
pydantic-settings 2.7.0 · redis 5.2.1 · structlog 24.4.0.
Dev: pytest 8.3.4 · pytest-asyncio 0.25.0 · httpx 0.28.1 · ruff 0.8.4.
Runtime image: `python:3.12-slim` (verified in Docker); host tests on Python 3.11.9.

**Mobile (constraints; exact versions locked in `pubspec.lock`):** Dart SDK ^3.13.0, Flutter >= 3.47
(verified on 3.50.1) · flutter_riverpod ^2.6.1 · go_router ^14.8.1 · dio ^5.8.0+1 ·
package_info_plus ^8.3.0 (resolved 8.3.1) · material_ui ^1.11.1 · cupertino_ui ^1.1.7 ·
intl (SDK-pinned) · flutter_lints ^5.0.0. Newer majors exist (riverpod 3, go_router 18,
package_info_plus 10, flutter_lints 6); upgrading is deliberately left for a later phase.

**Infrastructure:** postgres:16.6-alpine · redis:7.4-alpine.

## Known issues & limitations

1. iOS build and run are unverified (Windows host). `ios/` is generated but never compiled.
2. The app has not been launched on an emulator; behaviour is covered by widget tests only.
3. Theme and language choices are not persisted across app restarts (by design for Phase 01).
4. Android emulator must use `API_BASE_URL=http://10.0.2.2:8000`. Debug builds allow cleartext; release builds do not.
5. Physical devices cannot reach the loopback-bound backend (intentional security choice).
6. iOS simulator HTTP to `127.0.0.1` may need an ATS exception; not configured (unverifiable here).
7. `DATABASE_URL` is assembled in compose; Postgres passwords must be URL-safe.
8. A starlette/anyio DeprecationWarning appears in backend tests (third-party, harmless).
9. No migration revisions exist yet (no models in Phase 01).
10. CI workflows have not run on GitHub (nothing pushed).
11. Gradle warns that `package_info_plus` 8.3.1 applies the Kotlin Gradle Plugin, which future Flutter
    versions will reject. It builds today; the fix is the 10.x major upgrade, deferred to a later phase.

## Next steps

1. Optional: `flutter run` on an Android emulator with
   `--dart-define=API_BASE_URL=http://10.0.2.2:8000` and confirm "Connected", theme and
   language switching by hand.
2. Review the working tree and make the first commit (not done; needs approval).
3. Request Phase 01 acceptance. Phase 02 has not started.
