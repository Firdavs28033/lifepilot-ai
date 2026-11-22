# AI Action Protocol (Phase 06 + Prompt 006.1)

The model can only **suggest**. A suggestion becomes a change only after it is validated against
current data, shown to the user (old and new values), optionally edited, and explicitly
confirmed by the user for that exact revision; it then executes through the sync service.
**Status:** Implemented and tested (`tests/test_ai_actions.py`, `tests/test_ai_api.py`,
PostgreSQL concurrency test; app: `test/features/ai/recommendation_test.dart`). Fake provider
only: real-model suggestions are unverified.

## 1. Action registry

| Action | Available | Domain |
|--------|-----------|--------|
| `create_task` | yes | tasks (sync) |
| `update_task` (title, priority, description) | yes | tasks (sync) |
| `reschedule_task` (date, start, end) | yes | tasks (sync) — updates the same task, never duplicates it |
| `update_priority` | yes | tasks (sync) |
| `create_goal` (+ milestones) | yes | goals (sync) |
| `create_milestone` | yes | goals (sync) |
| `create_habit` | yes | habits (sync) |
| `create_memory` | yes | AI memory |
| `create_focus_session` | **no** | no focus-session domain exists; listed as unavailable (`GET /ai/actions/types`) and never proposed |

Anything else (deletes, completing tasks for the user, account, security or sharing changes)
is `unsupported_action` and never becomes a proposal. Payloads are strict Pydantic models
(`extra="forbid"`, length and range limits). The model's JSON arrives as a string field and is
parsed by trusted code. Suggestions dated before today are dropped.

## 2. Lifecycle and transitions

```
PROPOSED ─validate─▶ VALIDATED ─GET─▶ PREVIEWED ─confirm(rev)─▶ EXECUTING ─▶ EXECUTED (─undo─▶ undone_at)
    ▲   └─────────────▶ CONFLICT ◀───── (revalidation at confirm) ──┘   └──▶ FAILED / CONFLICT
    └──────── edit (new revision) from VALIDATED / PREVIEWED / CONFLICT
any open state ─▶ REJECTED (user) · EXPIRED (24 h)
```

| From | Allowed to |
|------|------------|
| proposed | validated, conflict, rejected, expired |
| validated | previewed, proposed (edit), validated, conflict, executing, rejected, expired |
| previewed | proposed (edit), validated, conflict, executing, rejected, expired |
| conflict | proposed (edit), validated, conflict, rejected, expired |
| executing | executed, failed, conflict |
| executed, rejected, expired, failed | — (terminal; Undo records `undone_at` and keeps the history) |

Transitions are enforced in `actions.py` (`TRANSITIONS`); anything else answers
`409 proposal_not_pending`. Migration 0004 mapped old rows: `pending → validated`,
`confirmed → executed`.

## 3. Validation (before preview and again right before execution)

Hard checks (the suggestion is dropped or the edit refused with `422 proposal_invalid`):
registry, schema, sensitive memory content (`422 proposal_sensitive_memory`), no change of the
target entity (`422 proposal_target_changed`).

Soft checks (status CONFLICT, the user can edit or pick an alternative):

| Code | Rule |
|------|------|
| `stale` | an update's `base_version` (server version when suggested) differs from the current version |
| `entity_deleted` | the task or goal no longer exists |
| `overlap` | a timed task overlaps another timed task that day (titles listed) |
| `duplicate` | a new task has the same title as a task already that day |
| `in_past` | the date is before the user's today, or the start is before now today (time zone from the app) |
| `outside_availability` | outside the window the user gave the planner |

For overlaps the server offers up to three free slots of the same length on the same day
(the planner window, otherwise 06:00–22:00, never earlier than now), nearest to the wanted time.
**Other tasks are never moved to make room.** Ownership: every query is scoped by the caller's
`user_id`; another user's proposal or entity id answers 404. Consent: validating, editing and
confirming require current AI consent (`403 ai_consent_required`); rejecting and undoing do not.

## 4. Editing

`PATCH /ai/actions/{id}` with `{"payload": {...changed fields}}` merges the user's changes, keeps
the original suggestion in `original_payload`, increments `revision`, clears the validation and
returns to PROPOSED. The update's `base_version` is kept: an edit never refreshes it, so changes
made elsewhere meanwhile still surface as `stale`.

## 5. Confirmation security

`POST /ai/actions/{id}/confirm` with `{"revision": N, "idempotency_key": "…"}`:

* **Bound to a validated revision:** only VALIDATED/PREVIEWED with `validated_revision == revision
  == N`; otherwise `409 proposal_not_validated` or `409 proposal_revision_mismatch`.
* **Revalidated:** the soft checks run again on current data; a new problem means CONFLICT and
  nothing executes.
* **Idempotent / replay-safe:** the row is locked (`SELECT … FOR UPDATE`); an executed proposal
  is returned unchanged for any repeat; the key is stored (unique per user) and reusing it for
  another proposal answers `409 idempotency_key_reused`. Operation ids are
  `uuid5(proposal_id, label)`, so even an interrupted EXECUTING run resumes without duplicates.
* **Transactional:** `SyncService.push(..., all_or_nothing=True)` applies every operation of the
  action (a goal and its milestones) or none; results still say which failed.
* **Expiry:** 24 h (`409 proposal_expired`, the app marks the card "Expired").
* The model never authorizes anything: confirmation is a separate authenticated request made
  when the user taps Apply (or confirms a selection dialog listing every change).

## 6. Batch confirmation

`POST /ai/actions/batch/confirm` with `{"items": [{"id", "revision"}], "idempotency_key"}`
(≤ 20 items) confirms each item independently with the same rules and returns one result per
item: `ok`, `status` (`executed`, `conflict`, …) or `error` (`proposal_not_validated`,
`not_found`, …). A failure never hides or undoes another item, and nothing unsuccessful is
reported as done. The app lists exactly the selected changes in a confirmation dialog first and
then shows "Applied: n · Not applied: m" with each item's outcome.

## 7. Undo

`POST /ai/actions/{id}/undo` for an EXECUTED action, once:

* created entities are deleted (tombstones), updated tasks get their previous values back —
  through `SyncService.push` with the version recorded at execution as `base_version`;
* if anything changed since (version differs, already deleted), the undo is refused with
  `409 undo_conflict` and nothing is written — newer user changes are never overwritten;
* all-or-nothing (a goal is removed together with its milestones);
* memories created by a suggestion are deleted;
* the proposal keeps its EXECUTED status and gains `undone_at` (history preserved);
* the app asks for confirmation before undoing anything other than a single created task.

## 8. Recommendation outcomes

`GET /ai/actions/outcomes` counts the last 90 days: proposed, executed, edited before execution,
rejected, expired, conflict/failed, undone, created/rescheduled tasks later completed, and tasks
moved again after the suggested time. These are facts, not judgements: acceptance is never
treated as proof that a suggestion helped. The planner receives the counts as `inferred`
context only when the user permits the `tasks` category. Nothing is used to train any model.

## 9. Plans and goals

`POST /ai/plans/propose` keeps only suggestions that pass `planning.validate_day_plan` (create or
reschedule, right day, timed, inside the window, no overlaps among themselves or with existing
tasks, no duplicates); accepted ones become proposals that remember the window for later
revalidation. Goal decomposition proposes a goal with milestones, or milestones for an existing
goal. All of them go through the same lifecycle.

## 10. Offline and sync

Proposals live on the server. Offline, nothing can be applied: the card says "Not applied:
you're offline. Nothing was changed", keeps the same idempotency key for the retry, and the
server validates again when the user applies online. Waiting suggestions are listed on Today
(`GET /ai/actions`) per account. Executed changes are ordinary sync revisions, so they appear in
incremental pulls on every device (the app triggers a sync after applying or undoing).

## 11. API summary

| Method | Path | Purpose |
|--------|------|---------|
| GET | `/ai/actions` | open suggestions |
| GET | `/ai/actions/types` | registry with availability |
| GET | `/ai/actions/outcomes` | outcome counts |
| GET | `/ai/actions/{id}` | one suggestion (marks VALIDATED → PREVIEWED) |
| PATCH | `/ai/actions/{id}` | edit → new revision |
| POST | `/ai/actions/{id}/validate` | check against current data |
| POST | `/ai/actions/{id}/confirm` | apply the validated revision |
| POST | `/ai/actions/batch/confirm` | apply several, result per item |
| POST | `/ai/actions/{id}/reject` | decline |
| POST | `/ai/actions/{id}/undo` | reverse if nothing changed since |
