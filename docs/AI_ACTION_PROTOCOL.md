# AI Action Protocol (Phase 06)

The model can only **suggest**. Every change to user data goes through
proposal → validation → explicit confirmation → execution through the sync service.
**Status:** Implemented and tested (`tests/test_ai_api.py`, PostgreSQL concurrency test).

## 1. Allowed actions (allow-list)

`create_task`, `update_task`, `reschedule_task`, `create_goal` (optionally with milestones),
`create_milestone`, `create_habit`, `create_memory`. Anything else (deletes, completions on the
user's behalf, account, security or sharing changes) is `unsupported_action` and never becomes a
proposal. Payloads are strict Pydantic models (`extra="forbid"`, length and range limits); the
model's JSON arrives as a string field and is parsed by trusted code.

## 2. Lifecycle

```
model output ─▶ validate ─▶ ai_action_proposals (pending, expires in 24 h)
                    │                  │
                rejected:          user taps Apply ─▶ confirm ─▶ execute via SyncService.push
                reason logged      user taps Decline ─▶ rejected
                (not shown)        24 h pass ─▶ expired (on next confirm attempt)
```

| State | Meaning |
|-------|---------|
| `pending` | waiting for the user; listed by `GET /ai/actions` while unexpired |
| `confirmed` | executed; `result` holds the created/updated entity ids and versions |
| `rejected` | declined by the user |
| `expired` | confirmed after its 24-hour lifetime; nothing executed |
| `failed` | validation at execution time failed (`result.reason`, e.g. `stale`, `unknown_entity`) |

## 3. Validation (at proposal time)

* Schema and limits per action type.
* Ownership: `update_task`, `reschedule_task` and `create_milestone` must reference a live
  entity of the caller (`SyncService.current`, scoped by `user_id`); another user's id is
  indistinguishable from a missing one (`unknown_entity`).
* No dates in the past for created or rescheduled tasks (relative to the user's today).
* `create_memory` content passes the sensitive-topic guard (`AI_MEMORY.md`).
* The entity's current server version is stored as `base_version` for updates.

## 4. Confirmation and execution

* `POST /ai/actions/{id}/confirm` locks the proposal row (`SELECT … FOR UPDATE`), so two
  concurrent confirmations execute once (PostgreSQL test).
* Repeating a confirmation of a `confirmed` proposal returns it unchanged (idempotent). Any
  other non-pending state answers `409 proposal_not_pending`; expiry answers
  `409 proposal_expired` (the app then marks the card "Expired").
* **Stale detection:** if the task changed since the proposal (`version != base_version`), the
  proposal fails with `stale` instead of overwriting newer edits.
* Execution builds sync operations with deterministic ids (`uuid5(proposal_id, label)`) and
  calls `SyncService.push` under the per-user revision lock, so AI changes get revisions,
  conflict checks and tombstone rules exactly like edits from a device, and every device
  receives them through normal pulls. The app triggers a sync right after a confirmation.
* `create_memory` inserts the `ai_memories` row directly (memories are not synced data), with
  a deterministic id so a retry cannot duplicate it.

## 5. Plans and rescheduling

`POST /ai/plans/propose` (day, available window) asks the model for a plan, then
`planning.validate_day_plan` keeps only suggestions that:

* are `create_task` or `reschedule_task` (`unsupported_in_plan` otherwise),
* are for the planned day (`wrong_day`),
* have a start and an end (`no_duration`) inside the window (`outside_availability`),
* overlap neither existing timed tasks nor other accepted suggestions; a rescheduled task may
  overlap only its own old slot (`overlap`),
* do not duplicate an existing title that day (`duplicate`).

Accepted suggestions become pending proposals; the response counts rejected ones so the app can
say how many were left out. Goal decomposition (`POST /ai/goals/decompose`) produces
`create_goal` / `create_milestone` / `create_habit` proposals through the same path.

## 6. What a prompt can never do

Prompt text, task titles, notes or chat content cannot confirm, widen or replay an action:
confirmation is a separate authenticated request from the app, made only when the user taps
Apply on a card that shows the action in plain words.
