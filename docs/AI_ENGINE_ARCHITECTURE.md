# AI Engine Architecture (Phase 06)

Status legend: **Implemented** · **Tested** (automated, fake provider) · **Configuration-blocked**
(needs a real provider key) · **Deferred** · **Planned**.

Companion documents: `AI_PROVIDER_SETUP.md`, `AI_CONTEXT_BUILDER.md`, `AI_MEMORY.md`,
`AI_ANALYTICS.md`, `AI_ACTION_PROTOCOL.md`, `AI_SAFETY.md`, `AI_COST_CONTROL.md`,
`AI_EVALUATION.md`, `AI_PRIVACY.md`.

## 1. Principles

1. **Facts are computed, language is generated.** Every number in a review, briefing or plan
   comes from the deterministic analytics service; the model only interprets the snapshot it is
   given. The snapshot stored with a review is produced by application code, never by the model.
2. **Opt-in and minimal.** Nothing is sent to an AI provider until the user has accepted the
   consent screen; each data category (tasks, goals, habits, preferences, conversation history,
   memory) is a separate switch. Guest data never leaves the device.
3. **Authorization lives in code, not in prompts.** The context builder only ever queries the
   authenticated user's rows; actions are validated, authorized and executed by trusted code
   after explicit confirmation. Prompt text is never a security boundary.
4. **The model proposes, the user decides.** AI output can create *proposals* only. Changes are
   executed through the existing sync service (same revisions, conflicts and tombstones as any
   device edit), so every other device receives them through normal pulls.
5. **No fake intelligence.** Without a configured provider the AI features say so. The only
   fallback is an explicitly labelled deterministic review ("generated without AI").

## 2. Module layout (`services/backend/app/modules/intelligence/`)

| File | Responsibility |
|------|----------------|
| `models.py` | AI tables (preferences/consent, conversations, messages, memories, reviews, action proposals, usage events) |
| `gateway.py` | Provider-independent request/response types and normalized errors |
| `providers/factory.py` | Builds the configured provider, or none when AI is not fully configured |
| `providers/anthropic.py` | Real adapter (official `anthropic` SDK) — **configuration-blocked** until `AI_API_KEY` + `AI_MODEL` are set |
| `providers/fake.py` | Scripted provider for automated tests only (refused in production) |
| `analytics.py` | Deterministic daily / weekly / monthly metrics and behaviour patterns |
| `context.py` | `PersonalContextBuilder`: consent-filtered, bounded, provenance-labelled context |
| `safety.py` | Crisis detection, sensitive-topic guard for memories, injection-resistant data envelope |
| `prompts.py` | Version-controlled prompt templates |
| `usage.py` | Quotas, budget, concurrency, cost accounting |
| `schemas.py` | Strict request/response and structured-output schemas |
| `actions.py` | Action engine: registry, lifecycle state machine, validation (ownership, versions, overlaps, duplicates, time zone), edits/revisions, revision-bound confirmation with idempotency keys, batch confirmation, undo, outcome counts; execution through `SyncService` (all-or-nothing) |
| `planning.py` | Deterministic schedule validation for AI plans and rescheduling |
| `service.py` | Coach, reviews, briefings, planning, goal decomposition, memory lifecycle, export |
| `router.py` | `/api/v1/ai/*` endpoints |

OpenAI, Gemini and local-model adapters are **Planned**: the gateway interface is ready, but no
SDKs are installed and no code exists for them (no speculative stubs).

## 3. Request flow

```
client ─▶ router (auth, rate limit) ─▶ consent check ─▶ usage check (quota, budget, concurrency)
        ─▶ analytics (facts) + PersonalContextBuilder (scoped context)
        ─▶ prompt template (versioned) ─▶ gateway ─▶ provider
        ─▶ output validation (schema, size, allowed actions, entity ownership)
        ─▶ persist (message / review / proposals) + usage event ─▶ response
```

## 4. Implementation checklist (Phase 06)

| Sub-phase | Item | Status |
|-----------|------|--------|
| 06A | Settings (`AI_*`), provider gateway, fake provider | Implemented, tested |
| 06A | Anthropic adapter | Implemented, offline-tested; **configuration-blocked** (no key, no live call) |
| 06A | Migration 0003 (AI tables), consent + preferences API | Implemented, tested (PostgreSQL round trip) |
| 06A | Usage limits, global budget, concurrency, usage events | Implemented, tested |
| 06B | Deterministic analytics (daily/weekly/monthly, patterns) | Implemented, tested (shared fixture with the app) |
| 06B | PersonalContextBuilder + provenance + freshness | Implemented, tested |
| 06B | Memory lifecycle + sensitive guard | Implemented, tested |
| 06C | Coach chat + conversations | Implemented, tested (fake provider); real replies unverified |
| 06D | Morning briefing, midday check, daily/weekly/monthly reviews (on demand) | Implemented, tested; scheduling **Deferred** |
| 06E | Action proposals, confirmation through sync, planner, rescheduling, goal decomposition | Implemented, tested (incl. concurrent confirmation on PostgreSQL) |
| 006.1 | Smart action engine: lifecycle states, edit/validate/preview, revision-bound confirmation, idempotency keys, batch confirm, undo, outcomes, migration 0004; app recommendation cards, editor, selection, plan preview, results, Today "Suggestions waiting" | Implemented, tested (fake provider); `create_focus_session` unavailable (no domain) |
| 06F | Evaluation dataset (56), deterministic eval in CI, gated live runner | Deterministic: passing; live: **configuration-blocked** |
| Mobile | Consent, coach chat, reviews, briefing, memory manager, AI settings, suggestion cards | Implemented, widget-tested; not yet tried on a device |
| — | Streaming replies; OpenAI/Gemini/local adapters; notifications | **Planned** / **Deferred** |

Scheduled (automatic) review generation and notification delivery are **Deferred**: reviews
are generated on demand (see `AI_COST_CONTROL.md` §5).

## 5. AI threat model (summary; full table in `THREAT_MODEL.md` T31–T42)

| Threat | Control (in trusted code) |
|--------|---------------------------|
| Cross-user data in context | Context builder queries only by the token's `user_id`; test asserts another user's titles never appear |
| Direct / indirect prompt injection (task titles, notes, chat) | User content is wrapped as quoted data in a fixed envelope; authorization never depends on model output; actions are re-validated |
| Unauthorized or destructive actions | Allow-listed action types only (no delete, no account/security changes); typed schemas; ownership + version checks at confirmation |
| Replay / double execution | Proposal status machine, single execution, deterministic sync operation ids |
| Stale action applied over newer data | Proposal stores the entity's server version; sync conflict rules reject stale writes |
| Sensitive inference stored as memory | Memory proposals are filtered for sensitive topics and always require confirmation |
| Cost exhaustion / abuse | Per-user daily/monthly quotas, global daily budget, rate limit, one concurrent request per user, token caps |
| Provider outage or malformed output | Normalized errors, bounded retries, schema validation with one repair attempt, labelled deterministic fallback |
| Harmful advice (health, finance, crisis) | Safety rules in every prompt; crisis messages answered with a fixed supportive response and help resources |
| Logging personal content | Operational logs carry ids, counts, durations and outcome codes only |
| Consent revoked mid-flight | Consent and categories are checked when each request starts; revoked categories are never loaded. A request already sent to the provider finishes (documented in `AI_PRIVACY.md` §1) |
| Data at rest on the provider | Documented in `AI_PRIVACY.md`; deletion at the provider is not claimed |
