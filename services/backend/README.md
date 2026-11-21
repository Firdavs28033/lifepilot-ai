# LifePilot AI — Backend (FastAPI)

Modular monolith. Phase 01 provides only the foundation: settings, logging,
error handling, health probes and `/api/v1/info`.

## Layout

```
app/
  main.py               create_app() factory, lifespan, middleware, routers
  core/
    config.py           environment-based Settings (secrets are SecretStr)
    logging.py          structlog setup (console in dev, JSON optional)
    context.py          request-id context variable
    request_context.py  request-id + request log + last-resort 500 middleware
    errors.py           standard error format + exception handlers
  infrastructure/
    database.py         async SQLAlchemy engine/session factory, Base, ping
    cache.py            Redis client factory, ping
  api/
    health.py           /health/live, /health/ready
    v1/                 /api/v1 routers (info)
  modules/              future domain modules (empty in Phase 01)
alembic/                async migration environment (no revisions yet)
tests/
```

## Local development (without Docker)

Requires Python 3.11+ and reachable PostgreSQL/Redis for readiness to pass.

```bash
cd services/backend
python -m venv .venv
. .venv/bin/activate            # Windows: .venv\Scripts\activate
pip install -r requirements-dev.txt
cp ../../.env.example .env      # edit values
uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
```

## Checks

```bash
ruff check .
ruff format --check .
pytest
```

## Migrations

```bash
alembic revision --autogenerate -m "describe change"   # once models exist
alembic upgrade head
```

`DATABASE_URL` is read from the environment; it is never stored in `alembic.ini`.

## Error format

```json
{ "error": { "code": "not_found", "message": "Resource not found.", "request_id": "…" } }
```

Validation errors add `details: [{field, message, type}]`. Submitted values are never echoed.
