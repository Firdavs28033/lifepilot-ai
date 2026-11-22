# AI Cost Control (Phase 06)

**Status:** Implemented and tested with the fake provider (`tests/test_ai_api.py`: quota, budget,
busy, usage accounting). Real spend has never been measured: no live call has been made.

## 1. Checks before every provider call (`usage.UsageGuard.check`)

| Order | Check | Error |
|-------|-------|-------|
| 1 | Per-user requests today (UTC day) < `AI_DAILY_USER_REQUEST_LIMIT` (40) | `429 ai_quota_exceeded` |
| 2 | Per-user requests in the last 30 days < `AI_MONTHLY_USER_REQUEST_LIMIT` (600) | `429 ai_quota_exceeded` |
| 3 | Estimated deployment spend today < `AI_GLOBAL_DAILY_BUDGET_USD` (5) | `503 ai_budget_exhausted` (logged as an event, no content) |
| 4 | No other AI request in flight for this user (per process) | `429 ai_busy` |

On top of these, the HTTP rate limit `ai_user` allows 30 AI requests per user per 15 minutes on
chat, review generation, plans and goal decomposition (Redis, like the auth limits).

A request counts towards quotas once it reached the provider (statuses `ok`,
`invalid_output`, `refused`, `timeout`, `error`). Crisis messages, deterministic reviews and
refused-before-sending requests cost nothing and are not counted.

## 2. Token caps

* Input: the context builder shrinks context to `AI_MAX_INPUT_TOKENS × 1.5` characters
  (≈ half the token budget), conversation history is the last 12 messages, chat input ≤ 4000
  characters.
* Output: `AI_MAX_OUTPUT_TOKENS` per request (2000), and schema length limits.
* Retries: `AI_MAX_RETRIES` SDK retries (default 1) plus at most one repair attempt for
  malformed output, each recorded as its own usage event.
* Chat uses `AI_LIGHT_MODEL` when set.

## 3. Cost accounting

Every provider call writes one `ai_usage_events` row: provider, answering model, feature,
input/output tokens, `estimated_cost` (tokens × configured price per million), status, latency.
No prompt or reply content is stored there or logged. Without prices the estimate is `null`,
so production refuses to start with AI enabled and no prices (`AI_PROVIDER_SETUP.md` §2).
Usage rows keep accounting after account deletion with `user_id` set to `NULL`.

Users see their own counts and limits (`GET /api/v1/ai/usage`, Profile → AI coach & privacy).

## 4. Avoiding repeat spend

* A review for the same period whose analytics snapshot hash is unchanged is returned from
  storage instead of being generated again; "Generate again" (`force`) is explicit.
* Morning briefings are generated only when the user taps the card.

## 5. Scheduling (deferred)

Automatic morning / midday / evening reviews and notification delivery are **Deferred**: there
is no scheduler or worker yet, and generating reviews for every user on a timer would spend
budget on reviews nobody opens. Reviews are generated on demand. Retention of usage events is
also deferred (no purge job yet).

## 6. Limits of these controls

* The in-flight check is per process; several backend replicas would allow one request per
  replica. The quotas and the budget are database-backed and hold across replicas, but the
  budget is checked before a call, so concurrent calls can overshoot it by a few requests.
* Prices are whatever the operator configured; they are not fetched from the provider.
