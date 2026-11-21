# Synchronization Architecture (Phase 05)

Wire format: `SYNC_PROTOCOL.md`. Conflict rules: `CONFLICT_RESOLUTION.md`.
Status legend: **Implemented** · **Planned** · **Blocked**.

## 1. Goals and non-goals

- Offline-first: every create/edit/delete is local first and works without a network.
- Authenticated users get the same data on every device; guest workspaces never upload.
- No silent data loss: conflicting edits are kept and shown to the user.
- Correctness does not depend on device clocks: ordering uses **server revisions**.
- Non-goals (this phase): background sync while the app is closed, real-time push,
  end-to-end encryption, sharing between accounts, AI features.

## 2. Synchronized entities

| Entity (`entity_type`) | Mobile table | Server table | Parent |
|------------------------|--------------|--------------|--------|
| `task` | `tasks` | `tasks` | – |
| `goal` | `goals` | `goals` | – |
| `milestone` | `goal_milestones` | `goal_milestones` | `goal` |
| `habit` | `habits` | `habits` | – |
| `habit_record` | `habit_records` | `habit_records` | `habit` |

Account preferences that already live on the server (display name, language, time zone in
`user_profiles`, Phase 04) are read with `GET /users/me`; they are not part of the outbox.
Not synchronized: tokens, credentials, outbox/cursor metadata, debug data, audit logs, guest
workspaces (unless explicitly imported), device preferences (theme, week start, reminders).

## 3. Components

```
Mobile (per workspace = one SQLite file)                 Backend (modular monolith)
┌───────────────────────────────────────────┐           ┌──────────────────────────────┐
│ Repositories (tasks/goals/habits)          │           │ /api/v1/sync/push  /pull     │
│   write row + outbox op in ONE transaction │           │   SyncService                │
│ SyncOutbox (sync_outbox table)             │  HTTPS    │   per-user lock + revisions  │
│ SyncEngine (single-flight per workspace)   │ ────────▶ │   handlers: planner, goals,  │
│   push → pull → status                     │  bearer   │   habits (entity modules)    │
│ SyncApplier (pulled changes, transaction)  │ ◀──────── │   sync_operations (idempot.) │
│ sync_meta (owner, cursor, last sync)       │           │ PostgreSQL (user-scoped PKs) │
│ sync_conflicts, sync_tombstones            │           └──────────────────────────────┘
└───────────────────────────────────────────┘
```

- **Backend modules:** `planner` (tasks), `goals` (goals, milestones), `habits` (habits,
  records): models + validated schemas + a *sync handler* each. `sync`: revisions, operation
  log, push/pull service, router. The sync module talks to entity modules only through the
  handler interface (`EntityHandler`), never their ORM models directly.
- **Mobile:** `core/sync/` holds the outbox, codec (row ↔ JSON), applier, engine and status;
  feature repositories call `SyncRecorder` inside their existing transactions.

## 4. Ownership and workspace binding

- Server: every life-data row has a composite primary key `(user_id, id)`; `user_id` always
  comes from the verified access token. Child rows reference `(user_id, goal_id|habit_id)`,
  so a child can never point at another account's parent (database-enforced).
- Mobile: `sync_meta.owner_user_id` binds a workspace to one account. It is written when an
  account workspace is created. The engine refuses to push or pull when the signed-in user
  differs from the owner, so pending operations can never be uploaded under another account.
  Guest workspaces have no owner: their writes create **no** outbox operations.

## 5. Change tracking (mobile outbox)

1. A repository writes the row (or deletes it) **and** appends an outbox operation in the same
   SQLite transaction (only in owned workspaces).
2. Operations carry a full entity snapshot (`upsert`) or a `delete`, plus the
   `base_version` = last server version the device knew for that entity (row column
   `server_version`, or `sync_tombstones` for deleted ids; `0` = never synced).
3. Coalescing: a new operation replaces an older **pending** (not yet sent) operation of the
   same entity (snapshot semantics). `upsert` after a pending `delete` keeps the delete's base.
4. The outbox survives restarts; operations leave it only when the server acknowledged them
   (`applied` / `already_applied`) or when the user resolves a conflict explicitly.

## 6. Sync run (single-flight per workspace)

1. Preconditions: signed in, online session (access token), workspace owner = user,
   no pending workspace choice. Otherwise status `local only` / `offline`.
2. **Push** up to 50 due operations (in creation order). Apply per-operation outcomes in one
   local transaction (versions, tombstones, conflicts, retries). Repeat while due ops remain
   (bounded per run).
3. **Pull** pages (200 changes) from `sync_meta.cursor`; apply each page and advance the cursor
   in the same transaction. Entities with pending or conflicted operations are not overwritten
   (the push answer brings the server state as a conflict instead).
4. `last_synced_at` is set only when the outbox has no due/sent operations left and the last
   pull page reported `has_more = false`.
5. Context check after every network await: if the account, session or workspace changed, the
   run stops without writing.

## 7. Triggers

App start / session restore, app returns to foreground, local mutation (debounced 2 s), manual
"Sync now", and a retry timer while operations are pending (exponential backoff with jitter,
1 s → 15 min). A failed request is the only reconnection signal: no connectivity plugin is
used, and connectivity is never treated as proof that the backend is reachable. No background
sync while the app is not running (OS restrictions; **Planned** later).

## 8. Initial sync, second device, full resync

- New/empty account workspace: pull from cursor `0` pages through all live rows and tombstones.
- Account workspace with unsynced legacy rows (created before Phase 05): they are **not**
  uploaded automatically; Profile offers "Upload this device's data" with the same consent
  screen as guest import.
- `410 cursor_expired` (tombstones older than the client cursor were purged): full resync =
  pull from `0`, then remove local rows that the server no longer has, except rows with
  pending/conflicted operations.

## 9. Guest data import (explicit consent)

- At the first sign-in on a device with guest data: "Keep separate" (default) or "Import into
  my account". Import opens a consent screen: categories (tasks, goals and milestones, habits
  and records) with counts and a clear statement that the data will be stored on the server.
- On confirm, the selected guest rows are **copied** into the account workspace and outbox
  operations are written in one transaction, then synced. Guest data stays untouched.
- Idempotent and resumable: operation ids are deterministic (`uuid5(user, entity, "import")`);
  rows already present are skipped; outbox operations survive restarts.

## 10. Deletion

Server rows become **tombstones** (`deleted_at`, new revision). Deleting a goal/habit also
tombstones its milestones/records. Tombstones are kept 90 days, then may be purged with
`purge_tombstones` (sets a per-user `tombstone_floor`; older cursors get `410` → full resync).
The purge job is implemented but **not scheduled** (Planned). Account deletion cascades every
row (no tombstones needed: the account and its sessions no longer exist, so no client can sync).

## 11. Local security (see SECURITY.md §4)

Workspaces are plain SQLite in app-private storage, protected by the OS sandbox and device
encryption only. New account workspaces live in `accounts/` under app support and are excluded
from Android backup/device transfer. **SQLCipher encryption is not implemented** and is a
release blocker for production.
