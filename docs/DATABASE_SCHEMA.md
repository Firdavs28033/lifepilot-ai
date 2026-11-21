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

**Implemented (Phase 01):** no tables. Only the infrastructure exists:
async SQLAlchemy engine, `Base` with a deterministic naming convention, and an
async Alembic environment with no revisions. A test asserts that no tables are
defined yet.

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
| identity | `users`, `user_credentials`, `sessions`, `refresh_tokens`, `mfa_factors` |
| planner/tasks | `tasks`, `task_schedules`, `plans` |
| goals | `goals`, `goal_milestones` |
| habits | `habits`, `habit_logs` |
| journal | `journal_entries`, `activities` |
| focus | `focus_sessions` |
| ai | `ai_consents`, `ai_memories`, `ai_reviews` (pgvector column later) |
| privacy | `data_export_requests`, `deletion_requests` |
| billing | `subscriptions`, `entitlements` |

None of these exist yet. They will be designed in their respective phases.
