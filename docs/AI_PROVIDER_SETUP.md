# AI Provider Setup (Phase 06)

**Status:** the Anthropic adapter is **Implemented** and covered by offline tests
(`tests/test_ai_anthropic_adapter.py`: an injected stand-in client checks request building and
error mapping), but **Configuration-blocked**: no API key exists in this project and no live
request has been made. Real AI functionality stays **unverified** until the steps in §4
have passed with a real key.

## 1. How the backend talks to a model

`app/modules/intelligence/gateway.py` defines the only interface domain code uses:

* `AIRequest(system, messages, max_output_tokens, json_schema, tier)` → `AIResult(text, model,
  input_tokens, output_tokens, parsed, provider_reference)`.
* Failures are a single `ProviderError(kind, retryable)` with kinds `not_configured`,
  `unavailable`, `timeout`, `rate_limited`, `refused`, `invalid_output`, `bad_request`, `auth`.
  The API turns them into `ai_unavailable` (503), `ai_timeout` / `ai_refused` /
  `ai_provider_error` (502); provider error text never reaches clients or logs.

`providers/factory.py` builds the provider from settings and returns nothing unless AI is fully
configured, in which case the API answers `ai_unavailable` and the app shows "AI isn't set up on
this server yet".

| Provider | Status |
|----------|--------|
| `anthropic` (official `anthropic==2.12.0` SDK) | Implemented, configuration-blocked |
| `fake` (scripted, `providers/fake.py`) | Tests only; refused when `APP_ENV=production` |
| OpenAI, Gemini, local models | **Planned**: no SDK installed and no adapter code |

## 2. Configuration (environment only)

| Variable | Default | Meaning |
|----------|---------|---------|
| `AI_ENABLED` | `false` | Master switch. Off means every AI endpoint answers `ai_unavailable`. |
| `AI_PROVIDER` | `anthropic` | `anthropic` or `fake` (tests). |
| `AI_MODEL` | — | Model id for coach, reviews, plans. Never hard-coded. |
| `AI_LIGHT_MODEL` | — | Optional cheaper model for `tier="light"` (chat); falls back to `AI_MODEL`. |
| `AI_API_KEY` | — | Secret (`SecretStr`); never logged, never in the mobile app. |
| `AI_REQUEST_TIMEOUT_SECONDS` | 45 | Per-request timeout. |
| `AI_MAX_RETRIES` | 1 | SDK retries for transient errors (bounded 0–3). |
| `AI_MAX_INPUT_TOKENS` | 24000 | Context budget (the builder shrinks context to fit). |
| `AI_MAX_OUTPUT_TOKENS` | 2000 | Output cap per request. |
| `AI_PROVIDER_FALLBACKS` | `true` | Use the provider's server-side refusal fallback where the model supports it. |
| `AI_DAILY_USER_REQUEST_LIMIT` / `AI_MONTHLY_USER_REQUEST_LIMIT` | 40 / 600 | Per-user quotas. |
| `AI_GLOBAL_DAILY_BUDGET_USD` | 5 | Deployment-wide daily spending cap. |
| `AI_PRICE_INPUT_PER_MTOK` / `AI_PRICE_OUTPUT_PER_MTOK` | — | Your provider's current prices; **required in production** so the cap can be enforced. |

Startup refuses production configurations that would be unsafe: `AI_PROVIDER=fake`; `AI_ENABLED`
with Anthropic but without key or model; missing prices. Empty values (`KEY=`) mean "not set".

Model choice: any current Anthropic model id works; for the highest quality at the time of
writing, `claude-opus-5-5` is a reasonable `AI_MODEL`, with a smaller model as
`AI_LIGHT_MODEL` if cost matters. Prices change: copy them from the provider's pricing page into
the two price variables rather than relying on this document.

## 3. What the Anthropic adapter does

* Uses `AsyncAnthropic` with the configured timeout and retries.
* Requests structured output (`output_config` JSON schema generated from the strict Pydantic
  output models), so replies are validated against the same schema server-side and again by
  the backend; one repair attempt follows a malformed answer.
* Handles `stop_reason == "refusal"` as `refused`.
* For models that accept it (ids starting with `claude-opus-5`, `claude-fable-5`,
  `claude-sonnet-5-5`), sends the `server-side-fallback-2026-07-01` beta with
  `fallbacks="default"` when `AI_PROVIDER_FALLBACKS=true`.
* Maps SDK exceptions to the gateway kinds (timeout, rate limit, auth/permission, bad request,
  not found, connection, other status errors).

## 4. Turning it on (operator steps, requires authorization and a spending cap)

1. Create a key in the provider console under the deployment's own account; store it only in
   the deployment's secret store (never in `.env.example`, the repository, CI logs or the app).
2. Set `AI_ENABLED=true`, `AI_PROVIDER=anthropic`, `AI_MODEL`, `AI_API_KEY`, both prices and a
   conservative `AI_GLOBAL_DAILY_BUDGET_USD`.
3. Restart the backend and check `GET /api/v1/ai/status` reports `configured: true`.
4. Run the live evaluation (`AI_EVALUATION.md` §3) with an explicit request cap. Record the
   results in `DEVELOPMENT_STATUS.md`. Only then may AI features be described as working.
5. Review the provider's data-retention terms and reflect them in `AI_PRIVACY.md` §4 and the
   consent text before inviting users.
