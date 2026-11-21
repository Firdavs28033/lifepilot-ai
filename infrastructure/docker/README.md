# Infrastructure — Docker

Phase 01 runs a **local development** stack only. The compose file lives at the
repository root (`docker-compose.yml`) so `docker compose` works from the root.
The backend image is defined in `services/backend/Dockerfile`.

| Service    | Image                  | Host binding                | Persistence            |
|------------|------------------------|-----------------------------|------------------------|
| `backend`  | built from source      | `127.0.0.1:8000`            | none (stateless)       |
| `postgres` | `postgres:16.6-alpine` | `127.0.0.1:5432` (tooling)  | volume `postgres_data` |
| `redis`    | `redis:7.4-alpine`     | `127.0.0.1:6379` (tooling)  | volume `redis_data`    |

All services share the private `lifepilot_internal` bridge network; the backend
reaches `postgres:5432` and `redis:6379` by service name.

## Security posture

- Ports are bound to the loopback interface only. Nothing listens on `0.0.0.0` of the host.
- Credentials come from `.env` (git-ignored). Compose fails fast if they are missing.
- Redis requires a password; the password is not visible in the container command line.
- The backend container runs as an unprivileged user.

This directory is reserved for future infrastructure assets (e.g. production
compose overrides, reverse-proxy config, database init scripts). Nothing here is
production-ready; production deployment is out of scope for Phase 01.
