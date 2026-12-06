# LifePilot AI

A global, privacy-first, AI-powered personal life operating system.
**PLAN → ACT → TRACK → ANALYZE → IMPROVE.**

> **Status: Early development.** LifePilot AI includes a Flutter mobile app and a FastAPI backend for personal planning and tracking, with account workflows and offline synchronization. See the [development status](docs/DEVELOPMENT_STATUS.md) for implemented and planned work.

## Repository

| Path                     | What                                              |
|--------------------------|---------------------------------------------------|
| `apps/mobile/`           | Flutter app (Riverpod, GoRouter, Dio, Material 3) |
| `apps/web/`              | Placeholder for a future Nuxt/Vue client          |
| `services/backend/`      | FastAPI modular monolith (PostgreSQL, Redis)      |
| `infrastructure/docker/` | Infrastructure notes                              |
| `docs/`                  | Vision, architecture, security, roadmap, status   |
| `docker-compose.yml`     | Local development stack                           |
| `CLAUDE.md`              | Engineering rules for AI-assisted development     |

## Prerequisites

- Git
- Docker Desktop / Docker Engine with Compose v2
- Python 3.11+ (backend without Docker)
- Flutter stable ≥ 3.47 (Dart ≥ 3.13); verified on 3.50.1 / Dart 3.14.0

## Quick start — backend stack

```bash
cp .env.example .env          # then replace every change-me value
docker compose up --build
```

- Liveness: <http://127.0.0.1:8000/health/live>
- Readiness: <http://127.0.0.1:8000/health/ready>
- Info: <http://127.0.0.1:8000/api/v1/info>
- API docs (non-production only): <http://127.0.0.1:8000/docs>

Stop with `docker compose down` (add `--volumes` to wipe local data).

## Quick start — mobile

See [`apps/mobile/README.md`](apps/mobile/README.md).

## Checks

```bash
# backend
cd services/backend && ruff check . && ruff format --check . && pytest
# mobile
cd apps/mobile && flutter gen-l10n && dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test
# infrastructure
docker compose config --quiet
```

## Documentation

- [Product vision](docs/PRODUCT_VISION.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Roadmap](docs/ROADMAP.md)
- [Database schema](docs/DATABASE_SCHEMA.md)
- [AI architecture](docs/AI_ARCHITECTURE.md)
- [Design system](docs/DESIGN_SYSTEM.md)
- [Security](docs/SECURITY.md)
- [Development status](docs/DEVELOPMENT_STATUS.md)

## License

[MIT](LICENSE)
