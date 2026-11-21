# Roadmap

Phases are sequential. A phase starts only after the previous one is accepted.
Scope beyond Phase 01 is **Planned** and may change.

| Phase | Name | Scope (summary) | Status |
|-------|------|-----------------|--------|
| 01 | Project Foundation | Monorepo, FastAPI + Flutter foundations, health/info, themes, l10n, Docker, CI, docs | **In progress** — see DEVELOPMENT_STATUS |
| 02 | Identity & Security | User model, registration/login, Argon2id, short-lived access + rotating refresh tokens, secure mobile token storage, rate limiting, sessions, account deletion skeleton | Planned |
| 03 | Core Planning | Tasks, daily/weekly planner, local offline storage (Drift), sync design | Planned |
| 04 | Goals & Habits | Goal hierarchy, habit tracking, streaks (deterministic) | Planned |
| 05 | Journal & Focus | Activity journal (verified vs user-reported), focus timer | Planned |
| 06 | Analytics | Deterministic life analytics, life balance | Planned |
| 07 | AI Foundation | Provider-independent LLM gateway, consent & processing policy, AI daily/weekly review, user-controlled AI memory | Planned |
| 08 | AI Coach & Voice | AI Life Coach, voice assistant | Planned |
| 09 | Integrations | Calendar integrations (explicit consent), health data | Planned |
| 10 | Finance & Wellbeing | Personal finance, health & wellbeing | Planned |
| 11 | Social & Monetization | Social accountability, freemium subscriptions | Planned |
| 12 | Web Client | Nuxt/Vue web app | Deferred |

Cross-cutting, every phase: tests, security review, localization (en/uz/ru),
documentation updates, `DEVELOPMENT_STATUS.md`.

Infrastructure items to schedule: Celery workers (with first background job),
pgvector (with AI memory), production deployment, observability, backups.
