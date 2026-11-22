# Phase 06 Report — Life Intelligence AI Engine (2026-11-22)

**Implementation:** complete for this phase, awaiting acceptance, **not committed**.
**Production AI readiness:** **not verified.** No provider key exists, no live AI request was
made, and the live evaluation has not run. Every AI behaviour below was tested with a scripted
fake provider.

## 1. Phase 05.1 verification
- Phase 05 is committed (`8f7f246`). The device-test fixes made afterwards ("Sync now" skips retry
  backoff, the updated guest card text) are in the working tree with a test, not yet committed.
- Account isolation was re-verified for AI: context is built only from the caller's rows
  (`test_context_never_contains_another_users_data`), and every AI table is scoped by `user_id`.
- Open blocker carried over: local SQLite workspaces are not encrypted (SQLCipher, T30). AI reads
  only server-side synced data, so this blocks release but not server-side AI processing.

## 2. AI architecture
A modular-monolith module `app/modules/intelligence`. Request flow: router (auth, rate limit) →
consent → usage guard → deterministic analytics + context builder → versioned prompt → gateway →
provider → strict output validation → persist + usage event. Principles: facts computed, language
generated; opt-in and minimal; authorization in code; the model proposes, the user decides; no
fake intelligence. See `AI_ENGINE_ARCHITECTURE.md`.

## 3. Provider implementations
- `anthropic` (official SDK 2.12.0): structured JSON output, refusal handling, optional
  server-side fallback beta, full error mapping. 13 offline tests with an injected client.
  **Configuration-blocked.**
- `fake`: scripted, for tests only; refused in production.
- OpenAI, Gemini, local: planned, no code. See `AI_PROVIDER_SETUP.md`.

## 4. Database migrations
`0003_ai_intelligence` (additive) adds 7 tables: `ai_preferences`, `ai_conversations`,
`ai_messages`, `ai_memories`, `ai_reviews`, `ai_action_proposals`, `ai_usage_events`. Verified on
PostgreSQL 16: upgrade, `alembic check`, downgrade to 0002 and back.

## 5. AI context architecture
`PersonalContextBuilder` loads only permitted categories for the authenticated user. It caps
lists and truncates text, never includes notes, labels provenance and adds freshness. It fits a
character budget, and both context and message go inside a neutralised `<user_data>` envelope.
See `AI_CONTEXT_BUILDER.md`.

## 6. Personal memory implementation
Memory is off by default. A memory is created only by the user or by an applied AI suggestion.
It is visible, editable and hard-deletable, can expire, and is limited to 20 per request.
AI suggestions on sensitive topics are refused. See `AI_MEMORY.md`.

## 7. Analytics formulas
Completion = completed ÷ planned (null if none). Habit consistency = done ÷ scheduled, and
unrecorded days are not counted as missed. Streaks use the app's rule. Minutes are planned, not
worked. Patterns appear only above documented thresholds. The shared fixture keeps the app and
the backend in agreement. See `AI_ANALYTICS.md`.

## 8. AI Coach implementation
- Chat supports conversations (new, resume, rename, delete), the last 12 messages when
  permitted, and suggestion cards.
- Crisis messages get a fixed localised reply without a provider call.
- The app handles not configured, no consent, offline, quota and busy states, and offers stop
  and retry.
- No streaming.

## 9. Daily and weekly reviews
- Review types: morning briefing, midday, daily, weekly and monthly. All are generated on
  demand from the stored analytics snapshot.
- A review is deduplicated by snapshot hash; `force` regenerates it.
- Without AI or consent the review is "deterministic only", and the app labels it that way.
- Users can add a reflection. Evidence references are filtered against the snapshot.
- There is no automatic scheduling.

## 10. Smart planning
- `plans/propose` takes a day and an availability window. Deterministic validation rejects
  suggestions that are on the wrong day, have no duration, fall outside the window, overlap
  (including each other), duplicate a task or use an unsupported action.
- Goal decomposition proposes milestones, habits and tasks.

## 11. AI action lifecycle
- Proposals are allow-listed and strictly typed. Ownership and dates are checked when proposed,
  and proposals expire after 24 h.
- Confirmation locks the row, is idempotent and detects stale data. Execution goes through
  `SyncService.push` with deterministic operation ids.
- Reject and expired states are handled. A PostgreSQL test confirms that concurrent
  confirmations execute only once. See `AI_ACTION_PROTOCOL.md`.

## 12. Flutter screens updated
- **Coach:** real chat with states, history, stop/retry and suggestion cards.
- **AI screens:** Consent, AI settings (categories, memory, style, memory manager, usage, turn
  off) and review detail.
- **Insights:** reviews section.
- **Today:** briefing card.
- **Planner and goal detail:** AI actions.
- **Profile:** AI coach & privacy, which replaces the old "AI memory — coming later" placeholder.
- **Other:**
  - New routes `/ai/consent`, `/ai/settings`, `/ai/review` (signed-in only).
  - 561 l10n keys in en/uz/ru.

## 13. Consent and privacy controls
- Opt-in per account with a versioned consent; separate switch per category.
- Guests never reach AI. Turning AI off is immediate.
- The account export (v3) has an `ai` section, and account deletion cascades to it.
- Copies held by the provider are not claimed as deleted. See `AI_PRIVACY.md`.

## 14. Prompt injection protections
- The envelope is neutralised for any tag spelling, and notes are excluded.
- Authorization and action execution never depend on model output.
- Payloads are validated by trusted code.
- Covered by API tests and 4 eval scenarios.

## 15. Cost-control implementation
- Per-user daily (40) and monthly (600) quotas, plus a global daily budget (USD, priced from
  configuration; prices are required in production).
- One in-flight request per user, an `ai_user` rate limit and token caps.
- Every call is recorded as a usage event, without content. See `AI_COST_CONTROL.md`.

## 16. Backend test results
`ruff check` clean, `ruff format --check` clean, `pytest` **234 passed, 17 skipped** (the skipped
tests are integration tests run separately). Integration against PostgreSQL and Redis:
**17 passed**.

## 17. Flutter test results
`dart format` (0 changed), `flutter analyze` clean, `flutter test` **252 passed**. This includes
21 AI tests and 3 shared-analytics tests.

## 18. AI evaluation results
- 56 synthetic scenarios.
- Deterministic: **43/43 passing**, plus the dataset-shape and checker tests.
- Live-model: **13 not run** (configuration-blocked).
- The set found three defects, all fixed (see DEVELOPMENT_STATUS).

## 19. Real provider verification status
**Unverified.** No key, no live request and no live evaluation. AI must not be described as
working until `AI_EVALUATION.md` §4 is met.

## 20. Android APK build result
`flutter build apk --debug` succeeded (`build/app/outputs/flutter-apk/app-debug.apk`). It was
not installed on a device: no device access was authorised for this phase.

## 21. Known issues
- No streaming. Stop only ignores a late reply; the server finishes the request, and it still
  counts towards usage.
- Reviews and notifications are not scheduled.
- Time zones are whole-hour offsets from the app, otherwise UTC.
- Postponements are not observable.
- The in-flight check is per process.
- Dates on a proposal are checked when it is proposed, not again at confirmation (bounded by the
  24 h expiry).

## 22. Security limitations
- Crisis and sensitivity detection is keyword-based.
- Provider retention is out of LifePilot's control.
- The budget can overshoot under concurrency.
- Local workspaces are unencrypted (SQLCipher is a release blocker).
- HS256 tokens (unchanged from Phase 04).

## 23. Required external configuration
- `AI_ENABLED=true`, `AI_PROVIDER=anthropic`, `AI_MODEL` (optionally `AI_LIGHT_MODEL`),
  `AI_API_KEY` in a secret store.
- `AI_PRICE_INPUT_PER_MTOK` and `AI_PRICE_OUTPUT_PER_MTOK` set from the provider's current
  prices, and a budget value.
- Then run the live evaluation with approval and a request cap, and review the provider's
  retention terms.

## 24. Files created and modified
- **Created, backend:**
  - `app/modules/intelligence/` (14 files, including `providers/`).
  - Migration `0003`.
  - Tests: `test_ai_api.py`, `test_ai_analytics.py`, `test_ai_eval.py`,
    `test_ai_anthropic_adapter.py`, `tests/eval/` (dataset and gated runner),
    `tests/fixtures/analytics_shared.json`.
- **Created, mobile:**
  - `lib/features/ai/` (domain, data, application, presentation).
  - Tests: `test/features/ai/ai_test.dart`, `test/features/insights/shared_analytics_test.dart`,
    `test/helpers/fake_ai.dart`.
- **Created, docs:** the ten `AI_*.md` files and this report.
- **Modified, backend:** config, main, API router, rate limits, identity export, sync service
  helpers, `requirements.txt`, alembic env, tests.
- **Modified, mobile:** coach (screen, controller, service), API client, account barrel and
  controller, Today, Insights, Planner, Goal detail, Profile, router and routes, `LifeNotice`,
  ARBs, tests.
- **Modified, repo:** `.env.example`, `docker-compose.yml`.
- **Modified, docs:** `CLAUDE.md`, `ARCHITECTURE`, `DATABASE_SCHEMA`, `SECURITY`, `THREAT_MODEL`,
  `ROADMAP`, `AI_ARCHITECTURE`, `DEVELOPMENT_STATUS`.

## 25. Manual testing instructions
1. `docker compose up -d --build`, then sign in on the app with a test account.
2. **AI Coach tab:** it shows "AI isn't set up on this server yet" (no key).
3. **Profile → AI coach & privacy:** complete consent with memory off.
4. **Insights → Daily review:** you get "Calculated facts only" with the correct counts.
5. **Coach:** send "I want to die". You get the fixed safety reply labelled "not AI-generated".
6. **With a key (after approval):** set the `AI_*` variables, restart, then chat and apply a
   suggestion. Check that it appears on a second device after sync.

## 26. Updated DEVELOPMENT_STATUS.md
The Phase 06 section in `DEVELOPMENT_STATUS.md` records status per area, the defects fixed,
every check run on 2026-11-22, deferred items and the dependency change.

## 27. Recommended Phase 07 tasks (not started)
1. With approval and a cap, configure the provider, run the live evaluation and review the
   replies.
2. Add SQLCipher for local workspaces (release blocker).
3. Add streaming chat with real cancellation.
4. Add a background worker for scheduled reviews, retention jobs (usage events, tombstones,
   audit) and notifications.
5. Make the in-flight limit and budget reservation safe across replicas.
6. Track postponements so the planner can learn rescheduling patterns.
7. Test the AI flows on a device in en, uz and ru, at large text sizes.
