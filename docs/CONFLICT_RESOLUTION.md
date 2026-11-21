# Conflict Resolution

Optimistic concurrency: every operation carries `base_version`, the server revision the device
last saw for that entity. The server compares it with the stored version. **No rule uses
device clocks.** Last-write-wins is never applied silently.

## 1. Server rules (per operation)

| Server state | Operation | Result |
|--------------|-----------|--------|
| Same `operation_id` applied before | any | `already_applied` (no change) |
| Entity missing | `upsert`, base 0 | Insert → `applied` |
| Entity missing | `upsert`, base > 0 | `conflict: deleted` (it was removed and purged) |
| Entity missing | `delete` | `already_applied` with version 0 (nothing to delete) |
| Live, version = base | `upsert` | Update → `applied` |
| Live, version = base | `delete` | Tombstone (+ children) → `applied` |
| Live, version ≠ base, same data | `upsert` | **Auto-merge**: no write, `applied` with the current version |
| Live, version ≠ base, different data | `upsert` | `conflict: version_mismatch` (+ server snapshot) |
| Live, base 0 (both devices created the same id) | `upsert` | Same data → auto-merge; else `conflict: exists` |
| Live, version ≠ base | `delete` | `conflict: version_mismatch` (someone edited what you deleted) |
| Tombstone, version = base | `upsert` | Restore → `applied` (the device knew about the deletion) |
| Tombstone, version ≠ base | `upsert` | `conflict: deleted` (edit vs. deletion elsewhere) |
| Tombstone | `delete` | `already_applied` (idempotent delete) |
| Parent tombstoned | child `upsert` | `conflict: parent_deleted` |
| Parent never existed | child `upsert` | `retry: parent_missing` |
| Invalid data / wrong record id | any | `rejected` |

"Same data" compares the meaningful fields only (not client timestamps). For habit records that
is `status`: two devices marking the same day "done" is not a conflict.

## 2. Habit records

A record's id is derived from `(habit_id, record_date)`, so there is exactly one record entity
per habit and day on every device and on the server (unique constraint as well). Unmarking a
day deletes the record (tombstone); marking it again later restores it with the known
tombstone version. Analytics count one record per habit/day, so syncing never double-counts.

## 3. Milestones

A milestone must belong to a goal of the same account (composite foreign key). Deleting a goal
tombstones its milestones in the same revision batch. Sort order is not unique on the server
(two devices may add milestones concurrently); display order is `(sort_order, id)`.

## 4. On the device

- A `conflict` or `rejected` result never touches local data. The operation stays in the outbox
  with status `conflict`/`failed`, a row is written to `sync_conflicts` (local snapshot +
  server snapshot), and Profile shows "Needs attention".
- Pulled changes do not overwrite entities that have pending or conflicted operations.
- The user resolves each item:
  - **Keep this device's version** → a new operation with `base_version` = the server version
    (an edit overwrites the server; a deletion deletes it; restoring a deleted item re-creates
    it).
  - **Use the other version** → the server snapshot is written locally (or the local row is
    deleted if the server deleted it), the operation is dropped.
- Rejected operations (invalid data) offer "Use the other version" (or "Remove from this
  device" when the server has nothing) — they are never retried automatically.

## 5. Guarantees

- No user edit is discarded without an explicit choice.
- A deletion made on one device is never undone by an older offline device (tombstone +
  version check); restoring requires knowing the tombstone or an explicit "Keep mine".
- Repeating an operation never applies it twice.
