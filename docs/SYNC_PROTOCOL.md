# Sync Protocol v1

All endpoints require `Authorization: Bearer <access token>` and are scoped to the token's user.
Errors use the standard body `{"error": {"code", "message", "request_id"}}`.

## 1. Server revisions and cursors

- Each user has a row in `sync_user_state` with `last_revision` (bigint). A push transaction
  locks this row (`SELECT … FOR UPDATE`) before writing and allocates consecutive revisions
  for every changed row (including cascaded tombstones). The lock is held until commit.
- Invariant: for one user, revision *n* is committed before revision *n + 1* is allocated, so a
  reader that has seen revision *n* will never later find a newly committed revision ≤ *n*.
  The cursor is therefore simply "highest revision applied"; no change can be skipped.
- Only the sync service writes life data, and it always takes the lock (tested on
  PostgreSQL with concurrent pushes and pulls).

## 2. Push — `POST /api/v1/sync/push`

Request (max 100 operations, body ≤ 1 MiB):

```json
{
  "protocol": 1,
  "operations": [
    {
      "operation_id": "uuid",            // client-generated, unique per user
      "entity_type": "task",              // task | goal | milestone | habit | habit_record
      "entity_id": "uuid",
      "op": "upsert",                     // upsert | delete
      "base_version": 0,                   // last server version the client saw (0 = new)
      "data": { ... }                     // full snapshot for upsert, omitted for delete
    }
  ]
}
```

Response `200`:

```json
{
  "results": [
    {"operation_id": "…", "status": "applied", "version": 42},
    {"operation_id": "…", "status": "already_applied", "version": 40},
    {"operation_id": "…", "status": "conflict", "reason": "version_mismatch",
     "server": {"version": 41, "deleted": false, "data": { ... }}},
    {"operation_id": "…", "status": "rejected", "reason": "invalid_data"},
    {"operation_id": "…", "status": "retry", "reason": "parent_missing"}
  ],
  "server_revision": 42
}
```

Batch semantics: operations are processed **in order** in one database transaction; each
operation runs in a savepoint, so one rejected/conflicting operation does not affect the
others. The response is sent only after the transaction committed (durable). If the
transaction fails, the request fails (`503`) and no operation is applied; the client retries
the same operation ids.

Idempotency: applied operations are recorded in `sync_operations (user_id, operation_id)` with
their entity and resulting version; a repeated id returns `already_applied` with the original
version and changes nothing. Conflicts, rejections and retries are not recorded (the client
resolves them with a new operation id).

Statuses:

| Status | Meaning | Client action |
|--------|---------|---------------|
| `applied` | Stored with a new revision `version` | Remove op; set row `server_version` |
| `already_applied` | Same `operation_id` was applied before | Same as applied |
| `conflict` | Base version or state mismatch (`version_mismatch`, `deleted`, `exists`, `parent_deleted`) | Keep local data; record conflict for the user |
| `rejected` | Permanent: invalid data, wrong record id, unknown entity | Keep local data; mark failed (visible); never retried |
| `retry` | Temporary (`parent_missing`: parent not stored yet) | Retry with backoff (max 8 attempts, then failed) |

Request-level errors: `401` (auth; client refreshes once), `413` (too large), `422` (envelope
invalid), `429` (rate limit, `Retry-After`), `503` (retry with backoff).

## 3. Pull — `GET /api/v1/sync/pull?cursor=<int>&limit=<1..500, default 200>`

```json
{
  "changes": [
    {"entity_type": "goal", "entity_id": "…", "version": 43, "deleted": false, "data": {...}},
    {"entity_type": "task", "entity_id": "…", "version": 44, "deleted": true, "data": null}
  ],
  "next_cursor": 44,
  "has_more": false,
  "server_revision": 44
}
```

Changes are ordered by `version` ascending across all entity types. `next_cursor` is the
version of the last returned change (or the request cursor when empty). The client applies a
page and stores `next_cursor` in the **same** local transaction. `410 cursor_expired` means the
cursor is older than the user's `tombstone_floor` → full resync from `0`.

## 4. Entity data (snapshot fields)

Dates are floating local `YYYY-MM-DD`; instants are ISO-8601 UTC strings. Client timestamps are
informational only and never used for conflict decisions.

| Entity | Fields |
|--------|--------|
| task | `title` (1–120), `description` (≤1000), `notes` (≤1000), `scheduled_date`, `start_minute` (0–1439), `end_minute` (> start, ≤1439, nullable), `priority` (low/medium/high), `category` (work/personal/health/learning/home/other), `status` (open/completed), `completed_at` (set iff completed), `created_at`, `updated_at` |
| goal | `title` (1–120), `description` (≤1000), `category` (career/education/health/finance/relationships/personal_growth/other), `target_date` (nullable), `status` (active/completed), `completed_at`, `created_at`, `updated_at` |
| milestone | `goal_id`, `title` (1–120), `is_done`, `completed_at` (set iff done), `sort_order` (≥0), `created_at`, `updated_at` |
| habit | `title` (1–80), `description` (≤500), `schedule_mask` (1–127, bit 0 = Monday), `start_date`, `status` (active/archived), `created_at`, `updated_at` |
| habit_record | `habit_id`, `record_date`, `status` (done/missed), `recorded_at`. **`entity_id` must equal `uuid5(NAMESPACE, "<habit_id>:<record_date>")`** (namespace `6f1c2c1e-6a35-4d8a-9a1f-6f0d7f3b9a10`), so the same habit/day is the same entity on every device. |

## 5. Limits and rate limits

Push: ≤100 operations, ≤1 MiB, 120 requests / 15 min per user. Pull: limit ≤500, 600 requests /
15 min per user. String fields are length-limited as above; unknown fields are rejected.

## 6. Compatibility

`protocol` must be `1`; other values are rejected with `422` so an outdated client cannot write
data it does not understand. Additive fields will be introduced with defaults; a breaking
change requires protocol `2` and a client update.

## 7. Retention

`sync_operations` and tombstones: 90 days (purge implemented as a service function, not yet
scheduled). Clients that were offline longer than the retention perform a full resync.
