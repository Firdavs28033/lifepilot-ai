# Roadmap

Phases are sequential. A phase starts only after the previous one is accepted.
Scope beyond the current phase is **Planned** and may change.

_2026-11-21: Phase 03 was redefined as Offline-First Persistence; Identity & Security moved to Phase 04 and later phases shifted._

_2026-11-21: Phase 02 was redefined as Premium UI/UX by the product owner; the former
Phase 02 (Identity & Security) and later phases moved down by one._

| Phase | Name | Scope (summary) | Status |
|-------|------|-----------------|--------|
| 01 | Project Foundation | Monorepo, FastAPI + Flutter foundations, health/info, themes, l10n, Docker, CI, docs | **Complete** (2026-11-21) |
| 02 | Premium UI/UX & Mobile Foundation (+ 02.1 refinement, 02.2 branding) | Design system, components, navigation, all screens, app icon, splash | **Implemented** (pending acceptance) |
| 03 | Offline-First Persistence | SQLite/Drift local database for tasks, goals, milestones, habits and records; migrations; offline operation; sync-ready ids | **In progress** |
| 04 | Identity & Security | Guest-first accounts: registration, email verification codes, login, Argon2id, 15-min JWT + rotating refresh tokens with replay detection, sessions, password change/reset, rate limiting, account export + deletion, Google/Apple (configuration-blocked), secure mobile storage, per-account local workspaces | Implemented — awaiting acceptance (not committed); SMTP and Google/Apple unverified; local DB encryption deferred |
| 05 | Cloud Sync & Multi-Device | Server copies of tasks, goals, milestones, habits and records; push/pull sync with outbox, conflicts, tombstones; consent-based guest import; export/deletion of synced data | Implemented (committed 8f7f246); SQLCipher and background sync deferred |
| 06 | Life Intelligence AI Engine (Master Prompt 006; absorbs the former Analytics, AI Foundation and AI Coach phases) | Provider gateway, consent per category, deterministic analytics, context builder, memory, coach chat, reviews and briefing, smart planner, goal decomposition, confirmed actions through sync, safety, cost control, evaluation set | Implemented — awaiting acceptance (not committed); real provider configuration-blocked/unverified; scheduled reviews, streaming and notifications deferred |
| 06.2 | Telegram Authentication (Prompt 006.2) | Telegram OIDC sign-in (code + PKCE), linking/unlinking, email-less accounts, connected accounts screen; future Telegram assistant documented only | Implemented — awaiting acceptance; real sign-in verified once on Android via a temporary tunnel; off by default |
| 07+ | Journal & Focus, Voice, Life balance | Activity journal (verified vs user-reported), focus timer, voice assistant | Planned (renumbering to be agreed) |
| 10 | Integrations | Calendar integrations (explicit consent), health data | Planned |
| 11 | Finance & Wellbeing | Personal finance, health & wellbeing | Planned |
| 12 | Social & Monetization | Social accountability, freemium subscriptions | Planned |
| 13 | Web Client | Nuxt/Vue web app | Deferred |

Cross-cutting, every phase: tests, security review, localization (en/uz/ru),
documentation updates, `DEVELOPMENT_STATUS.md`.

Infrastructure items to schedule: Celery workers (with first background job),
pgvector (with AI memory), production deployment, observability, backups.
