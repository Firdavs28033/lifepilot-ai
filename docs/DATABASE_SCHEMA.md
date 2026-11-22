# Database Schema

Two databases exist in LifePilot:

1. **Mobile local database (Phase 03, implemented):** SQLite via Drift, on the device,
   offline-first, no account. Section A.
2. **Backend database (planned):** PostgreSQL. Section B (unchanged since Phase 01).

---

## A. Mobile local database (SQLite + Drift) [Implemented: Phase 03]

Source: `apps/mobile/lib/core/data/` (database, tables, codecs).
File: `lifepilot.sqlite` in the app's private *application support* directory
(Android `/data/data/ai.lifepilot.lifepilot/...`, iOS `Library/Application Support`).
Not readable by other apps. Not encrypted yet (see Known limitations).

### Conventions

| Concern | Rule |
|---------|------|
| Primary keys | `TEXT` UUID v4 generated on device (`newUuid()`), stable for future sync |
| Instants (`created_at`, `updated_at`, `completed_at`, `recorded_at`) | `INTEGER` Unix epoch **milliseconds, UTC** |
| Calendar dates (`scheduled_date`, `target_date`, `start_date`, `record_date`) | `TEXT` `YYYY-MM-DD` in the user's **local calendar** (floating, no time zone) |
| Times of day (`start_minute`, `end_minute`) | `INTEGER` minutes after local midnight, 0-1439 (floating) |
| Enums | `TEXT` with `CHECK (... IN (...))` |
| Booleans | `INTEGER` 0/1 |
| Foreign keys | `PRAGMA foreign_keys = ON` on every open; child rows `ON DELETE CASCADE` |
| Writes | Each user action is one transaction |

Floating local dates/times mean a task planned for 09:00 stays at 09:00 when the user
travels across time zones (planner semantics). Instants are UTC for ordering and sync.

### Tables (schema version 1)

**tasks**

| Column | Type | Constraints |
|--------|------|-------------|
| id | TEXT | PK |
| title | TEXT | NOT NULL, 1-120 chars |
| description, notes | TEXT | NULL, <= 1000 chars |
| scheduled_date | TEXT | NOT NULL, `YYYY-MM-DD` |
| start_minute | INTEGER | NOT NULL, 0-1439 |
| end_minute | INTEGER | NULL, > start_minute and <= 1439 |
| priority | TEXT | `low`, `medium`, `high` |
| category | TEXT | `work`, `personal`, `health`, `learning`, `home`, `other` |
| status | TEXT | `open`, `completed` |
| completed_at | INTEGER | NULL; set if and only if status = `completed` (CHECK) |
| created_at, updated_at | INTEGER | NOT NULL |

Indexes: `ix_tasks_date_start (scheduled_date, start_minute)`, `ix_tasks_status (status)`.

**goals**

| Column | Type | Constraints |
|--------|------|-------------|
| id | TEXT | PK |
| title | TEXT | NOT NULL, 1-120 chars |
| description | TEXT | NULL |
| category | TEXT | `career`, `education`, `health`, `finance`, `relationships`, `personal_growth`, `other` |
| target_date | TEXT | NULL, `YYYY-MM-DD` |
| status | TEXT | `active`, `completed` |
| completed_at | INTEGER | NULL; set if and only if status = `completed` (CHECK) |
| created_at, updated_at | INTEGER | NOT NULL |

Index: `ix_goals_status (status)`.

**goal_milestones**

| Column | Type | Constraints |
|--------|------|-------------|
| id | TEXT | PK |
| goal_id | TEXT | NOT NULL, FK `goals.id` ON DELETE CASCADE |
| title | TEXT | NOT NULL, 1-120 chars |
| is_done | INTEGER | 0/1 |
| completed_at | INTEGER | NULL; set if and only if is_done = 1 (CHECK) |
| sort_order | INTEGER | NOT NULL, >= 0; UNIQUE (goal_id, sort_order) |
| created_at, updated_at | INTEGER | NOT NULL |

**habits**

| Column | Type | Constraints |
|--------|------|-------------|
| id | TEXT | PK |
| title | TEXT | NOT NULL, 1-80 chars |
| description | TEXT | NULL (the habit note) |
| schedule_mask | INTEGER | 1-127; bit 0 = Monday ... bit 6 = Sunday |
| start_date | TEXT | NOT NULL, `YYYY-MM-DD`; days before it are "not scheduled" |
| status | TEXT | `active`, `archived` (archived is reserved; not used by the UI yet) |
| created_at, updated_at | INTEGER | NOT NULL |

**habit_records**

| Column | Type | Constraints |
|--------|------|-------------|
| id | TEXT | PK |
| habit_id | TEXT | NOT NULL, FK `habits.id` ON DELETE CASCADE |
| record_date | TEXT | NOT NULL, `YYYY-MM-DD`; UNIQUE (habit_id, record_date): no duplicates |
| status | TEXT | `done`, `missed` (explicit user marks only) |
| recorded_at | INTEGER | NOT NULL |

A day **without** a record is "not recorded"; it is never stored as missed. Clearing a mark
deletes its row (explicit user action).

### Schema v2 (Phase 05)

Migration 1 → 2 (tested with drift's `SchemaVerifier`, data-integrity test included):
`server_version INTEGER NOT NULL DEFAULT 0` on the five data tables; `goal_milestones` rebuilt
(rows copied) without the `(goal_id, sort_order)` unique key; habit record ids rewritten to
the deterministic `uuid5(habit_id:date)`; new tables `sync_outbox` (durable operations),
`sync_meta` (owner, cursor, last sync), `sync_conflicts` (operations awaiting the user) and
`sync_tombstones` (known server versions of deleted ids). Nothing is dropped or reset.

### Workspaces (Phase 04)

The same schema is used for every local workspace file: the guest workspace (initially the
original `lifepilot.sqlite`) and one file per account that signed in on the device
(`accounts/lifepilot_acct_<random>.sqlite` since Phase 05; excluded from Android backups). The mapping (account id → file name) is a non-sensitive
preference (`WorkspaceRegistry`). Files are never moved, merged or deleted by the app;
"use with my account" re-assigns the guest file to the account and starts a new empty guest
file. Sign-out always switches to the guest workspace.

### Migrations

- `schemaVersion = 1` (first persistent schema). `onCreate` creates all tables and indexes.
- `onUpgrade` is step-by-step (`from -> from + 1`), additive, and never drops user data.
  Schema snapshots live in `apps/mobile/drift_schemas/`; tests verify the created schema
  against them.
- A database **newer** than the app (downgrade) is refused with an error instead of being
  rebuilt. No destructive fallback, no reset on startup.

### Data lifecycle

| Event | Effect on local data |
|-------|----------------------|
| First launch of Phase 03 build | Empty database created. In-memory prototype data from Phase 02 builds was never written to disk, so there is nothing to migrate. Preferences (`shared_preferences`) are kept. |
| App restart / device reboot | Data kept |
| App update | Data kept; schema migrated step by step if needed |
| Delete task (with Undo) | Row deleted; Undo re-inserts the same row (same id, timestamps) |
| Delete goal / habit (confirmed) | Row and its milestones / records deleted (cascade) |
| Uninstall, or "Clear storage" in system settings | Data deleted by the OS (no backup or sync yet) |

### Future synchronization requirements (not implemented)

- Server tables mirror these with `user_id`; device UUIDs are kept as server ids.
- Every row carries `updated_at` (UTC ms) for last-writer-wins or merge; deletions will need
  tombstones (a `deleted_at` column) before sync, added through a migration.
- Floating dates and minutes stay floating on the server; the user's IANA time zone is
  stored on the profile.
- Sync only after explicit sign-in (Phase 04) and user consent.

---

## B. Backend database (PostgreSQL)

## Status

**Implemented (Phase 04):** identity tables only, created by Alembic revision `0001`
(`services/backend/alembic/versions/*_0001_identity_tables.py`). Verified on PostgreSQL 16:
`alembic upgrade head`, `alembic check` (no drift between models and migration) and a
`downgrade base` / `upgrade head` round trip. Life data (tasks, goals, habits) is **not** on
the server; it stays in the device workspaces (section A).

Apply migrations explicitly (the container does not migrate on start):
`alembic upgrade head` with `DATABASE_URL` set.

### Identity tables (revision 0001)

All timestamps are `timestamptz` in UTC (`UTCDateTime` rejects naive values). Primary keys are
application-generated UUIDs (v4).

| Table | Columns (key points) | Constraints / indexes |
|-------|----------------------|-----------------------|
| `users` | `id`, `email` (as entered; NULL for Telegram accounts without one, revision 0005), `normalized_email` (trimmed, lower-case; NULL likewise), `pending_email` (added, not yet verified; 0005), `password_hash` (Argon2id; NULL for external-only accounts), `email_verified_at`, `account_status` (`active`/`disabled`), `created_at`, `updated_at` | `uq_users_normalized_email` (several NULLs allowed), `ck_users_account_status_valid` |
| `user_profiles` | `user_id` (PK, FK), `display_name` (≤80), `avatar_reference`, `preferred_language` (`en`/`uz`/`ru`), `timezone` (IANA, validated), timestamps | FK → `users` `ON DELETE CASCADE` |
| `auth_sessions` | `id`, `user_id`, `token_family_id`, `refresh_token_hash` (HMAC-SHA256 hex), `device_label`, `created_at`, `expires_at` (absolute, 30 d), `last_used_at`, `revoked_at`, `revoke_reason` | unique `token_family_id`, unique `refresh_token_hash`, `ix_auth_sessions_user_id_revoked_at`, FK cascade |
| `auth_refresh_token_history` | `id`, `session_id`, `token_hash`, `rotated_at` | unique `token_hash`, index `session_id`, FK → `auth_sessions` cascade |
| `external_identities` | `id`, `user_id`, `provider` (`google`/`apple`/`telegram` since 0005), `provider_subject`, timestamps | `uq_external_identities_provider_subject`, `ck_…_provider_valid`, FK cascade |
| `external_auth_transactions` (0005) | `id`, `provider`, `purpose` (`login`/`link`), `user_id` (link only), `state_hash`, `app_challenge` (S256), `handoff_hash`, `status` (`started`/`authorized`/`failed`/`completed`), `failure`, `provider_subject` + `profile_name` (only between callback and completion), `device_label`, `created_at`, `expires_at`, `completed_at` | unique `state_hash`, unique `handoff_hash`, index `expires_at`, FK → `users` cascade; expired rows deleted on each start. Downgrade 0005 refuses while email-less accounts or Telegram identities exist |
| `email_verification_tokens` | `id`, `user_id`, `code_hash`, `expires_at`, `used_at`, `attempts`, `created_at` | index `user_id`, FK cascade |
| `password_reset_tokens` | same shape as verification tokens | index `user_id`, FK cascade |
| `security_audit_events` | `id`, `user_id` (nullable), `session_id`, `event_type`, `details` (JSON, non-secret), `created_at` | FK → `users` `ON DELETE SET NULL`; indexes `created_at`, (`user_id`, `created_at`) |

### Life data and sync tables (revision 0002, Phase 05)

Additive only (no existing table changed). Verified on PostgreSQL 16: `upgrade head`,
`alembic check`, `downgrade 0001` + `upgrade head`.

| Table | Key columns | Constraints |
|-------|-------------|-------------|
| `tasks`, `goals`, `habits` | PK `(user_id, id)`; same fields as the mobile tables; `server_version` (bigint revision), `deleted_at` (tombstone), `created_at`/`updated_at` (server clock), `client_created_at`/`client_updated_at` (device clock, informational) | FK `user_id → users ON DELETE CASCADE`; CHECKs mirror the mobile schema; index `(user_id, server_version)` |
| `goal_milestones` | PK `(user_id, id)`, `goal_id`, … | FK `(user_id, goal_id) → goals(user_id, id) ON DELETE CASCADE` (a child can only belong to the same account) |
| `habit_records` | PK `(user_id, id)`, `habit_id`, `record_date`, `status` | FK `(user_id, habit_id) → habits`; **unique `(user_id, habit_id, record_date)`**; id = `uuid5(namespace, "habit_id:date")` |
| `sync_user_state` | `user_id` PK, `last_revision`, `tombstone_floor` | locked `FOR UPDATE` by every push |
| `sync_operations` | PK `(user_id, operation_id)`, entity, resulting `version` | idempotency log, 90-day retention |

Deleted rows stay as tombstones (content kept until purge; 90-day retention; purge implemented
as `SyncService.purge_tombstones`, **not scheduled**). Account deletion removes every row of
the account through the cascades.

### AI tables (revision 0003, Phase 06)

Additive only. Verified on PostgreSQL 16: `upgrade head`, `alembic check`, `downgrade 0002` +
`upgrade head`. Every table carries `user_id`; all queries are scoped by it.

| Table | Key columns | Constraints / notes |
|-------|-------------|---------------------|
| `ai_preferences` | `user_id` PK, `ai_enabled`, `memory_enabled`, `permitted_categories`, `coaching_style`, `preferred_language`, `review_times`, `consent_version`, `consented_at` | FK `users ON DELETE CASCADE` |
| `ai_conversations` | `id`, `user_id`, `title`, timestamps | cascade from users |
| `ai_messages` | `id`, `conversation_id`, `user_id`, `role`, `content`, `status` (`complete`/`failed`/`safety`) | cascade from conversation and user |
| `ai_memories` | `id`, `user_id`, `memory_type`, `content` (≤ 500), `source` (`user`/`ai_proposal`), `confidence`, `user_confirmed`, `expires_at` | hard delete |
| `ai_reviews` | `id`, `user_id`, `review_type`, `period_start/end`, `analytics_snapshot` (app-computed), `snapshot_hash`, `content`, `prompt_version`, `generation_status`, `reflection` | snapshot hash deduplicates regeneration |
| `ai_action_proposals` | `id`, `user_id`, `action_type`, `summary`, `payload`, `status`, `expires_at`, `result`, `conversation_id`/`review_id` (SET NULL) | locked `FOR UPDATE` on confirm |
| `ai_usage_events` | `id`, `user_id` (SET NULL on delete), provider, model, feature, tokens, `estimated_cost`, `request_status`, `latency_ms` | no content; retention job deferred |

**Revision 0004 (Prompt 006.1, additive):** `ai_action_proposals` gains `original_payload`,
`explanation`, `evidence`, `revision`, `validated_revision`, `validation`, `edited`,
`idempotency_key` (unique with `user_id`), `undo`, `executed_at`, `undone_at`; the status check
becomes `proposed | validated | previewed | executing | executed | rejected | expired | conflict |
failed` (old rows: `pending → validated`, `confirmed → executed`). Verified on PostgreSQL 16:
upgrade, `alembic check`, downgrade 0003 + upgrade.

**Deviation from the Phase 04 prompt (documented in AUTHENTICATION.md §7):** display name,
language and time zone live only in `user_profiles`, not duplicated on `users`.

**Never stored:** raw passwords, raw refresh tokens, raw one-time codes, access tokens, IP
addresses, user agents.

**Deletion:** deleting a `users` row cascades to profile, sessions, token history, codes and
external identities; audit events keep their row with `user_id = NULL` (anonymised, 180-day
retention; purge not automated yet).

## Conventions [Implemented]

- PostgreSQL 16. Access only via async SQLAlchemy 2.x + asyncpg.
- Constraint names: `pk_<table>`, `fk_<table>_<col>_<ref>`, `uq_<table>_<col>`,
  `ix_<label>`, `ck_<table>_<name>`.
- Schema changes only through Alembic migrations; migrations are reviewed like code.

## Conventions [Planned]

- Primary keys: UUID (v7 preferred for index locality) generated by the application.
- Every table: `created_at`, `updated_at` (`timestamptz`, UTC).
- Every user-owned table has `user_id NOT NULL` with an index and FK to `users`
  (`ON DELETE CASCADE` so account deletion removes owned data).
- All queries for user data are scoped by `user_id` in the service layer;
  PostgreSQL Row-Level Security will be evaluated as defense in depth.
- Soft delete only where product needs undo; account deletion is a hard delete
  after a grace period.
- Times stored in UTC; the user's IANA time zone stored on the profile.
- Activity records carry a `provenance` enum:
  `verified | user_reported | inferred | unknown` (see AI_ARCHITECTURE.md).
- Sensitive free text (journal) is a candidate for application-level encryption; decision deferred to Phase 05.

## Planned entities (sketch, subject to change)

| Module | Tables |
|--------|--------|
| identity | Implemented (above); later: `mfa_factors`, account-linking records |
| planner/tasks | `tasks`, `task_schedules`, `plans` |
| goals | `goals`, `goal_milestones` |
| habits | `habits`, `habit_logs` |
| journal | `journal_entries`, `activities` |
| focus | `focus_sessions` |
| ai | `ai_consents`, `ai_memories`, `ai_reviews` (pgvector column later) |
| privacy | `data_export_requests`, `deletion_requests` |
| billing | `subscriptions`, `entitlements` |

Apart from identity, none of these exist yet. They will be designed in their respective phases.
