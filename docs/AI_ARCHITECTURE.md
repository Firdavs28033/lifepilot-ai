# AI Architecture

**Status: superseded by Phase 06.** This was the Phase 01 plan; the implemented design is in
`AI_ENGINE_ARCHITECTURE.md` and its companion documents.

## 1. Goals

AI in LifePilot interprets the user's *verified* data to produce reviews,
recommendations and coaching. It must be truthful, consent-based, provider-independent
and under the user's control.

## 2. Provider-independent gateway

```
modules (planner, analytics, coach, …)
            │  domain request (no vendor types)
            ▼
     ai.gateway  ── policy checks (consent, data scope, redaction, quotas)
            │
            ▼
  ProviderAdapter interface ──┬── OpenAI adapter
                              ├── Anthropic adapter
                              ├── Google Gemini adapter
                              └── Local LLM adapter (self-hosted)
```

- Domain code never imports a vendor SDK; it calls the gateway with typed requests.
- Adapters translate to/from each provider; selection by configuration per feature.
- Gateway responsibilities: consent enforcement, data minimization/redaction,
  prompt templates (versioned), timeouts/retries, cost & rate limits, structured
  output validation, audit metadata (no content logging by default).
- Provider API keys are server-side secrets only; never shipped in the mobile app.

## 3. Deterministic facts, generated interpretation

1. The backend computes all numbers (completion rates, streaks, time totals, trends)
   with ordinary, tested code.
2. The LLM receives those computed facts as structured input.
3. The LLM produces interpretation and suggestions; its output is validated against a
   schema. Any number in the output must come from the input facts.
4. If data is insufficient, the AI says so instead of guessing.

## 4. Data provenance

Every activity datum carries one of:

| Provenance     | Meaning                                  | How AI may phrase it |
|----------------|------------------------------------------|----------------------|
| `verified`     | Measured by app/integration (e.g. timer) | "You focused for 2h 10m" |
| `user_reported`| Entered by the user                      | "You noted that…" |
| `inferred`     | Derived by heuristics/AI                 | "It looks like… (estimate)" |
| `unknown`      | No data                                  | "I don't have data for…" |

AI must never present inferred or unknown information as fact.

## 5. User control

- **Consent:** AI processing is opt-in per feature; consent records are stored with
  policy version and timestamp; revocable at any time.
- **Confirmation:** AI may propose changes (reschedule tasks, edit goals) but applies
  important changes only after explicit user confirmation.
- **AI memory:** stored memories are listed in the app, editable and deletable;
  the user can disable memory entirely. Included in data export; removed on deletion.
- **Transparency:** the app indicates when content is AI-generated and which data
  categories were used.

## 6. Privacy & security

- Send the minimum data needed; prefer aggregates over raw journal text.
- Strip direct identifiers (name, email, phone) before provider calls where possible.
- Prefer providers/contracts with zero data retention and no training on user data;
  document each provider's processing terms before enabling it.
- Prompt-injection defense: user content is passed as data, never as instructions;
  tools exposed to the model are allow-listed and side effects require confirmation.

## 7. Future components

pgvector for memory retrieval, Celery for scheduled reviews, evaluation harness for
prompt changes. All **Planned**.
