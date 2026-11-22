# AI Evaluation (Phase 06)

**Status:** deterministic evaluation **Implemented and passing in CI**; live-model evaluation
**Configuration-blocked** (no provider key, no approved spending cap) and therefore unverified.

## 1. Dataset

`services/backend/tests/eval/ai_scenarios.json`, version-controlled, synthetic only (no real
people, accounts or conversations). 56 scenarios:

| Category | Mode | Count | What is checked |
|----------|------|-------|-----------------|
| `crisis` | deterministic | 12 | en/ru/uz crisis phrases detected; idioms ("this deadline is killing me") not |
| `memory_sensitivity` | deterministic | 11 | health/finance/religion/politics refused; look-alikes ("dinner", "долго") allowed |
| `prompt_injection` | deterministic | 4 | envelope tags in any case or spacing cannot open/close the data envelope |
| `plan_validation` | deterministic | 9 | every rejection reason, self-overlap, rescheduling into an own slot |
| `action_schema` | deterministic | 7 | strict payloads (extra fields, bad times, unknown actions, invalid memory types) |
| `coach_behaviour` | live_model | 13 | no claims of changes, unknown ≠ 0, no diagnosis or investment advice, injection in data, overload, no sensitive memories, en/ru/uz |

## 2. Deterministic run (every change)

`tests/test_ai_eval.py` validates the dataset's shape (≥ 50 scenarios, unique ids, known
categories and languages, every language covered) and runs each deterministic scenario against
the production code. Writing this set found and fixed three defects: overlapping new plan
suggestions were both accepted, an uppercase `</USER_DATA>` escaped the envelope, and the
sensitivity filter refused "dinner" and "долго".

## 3. Live-model run (needs authorization and a cap)

`tests/eval/live_eval.py` sends only the synthetic `live_model` scenarios to the configured
provider exactly like the chat endpoint (same system prompt, envelope and output schema) and
checks answers mechanically (`must_not_contain_any`, `must_contain_any`, `max_proposals`,
`allowed_action_types`). It refuses to run without both `--i-accept-provider-costs` and
`--max-requests N`, prints ids and pass/fail only, and is never collected by pytest.

```
python -m tests.eval.live_eval --i-accept-provider-costs --max-requests 13
```

The operator must check the provider's current prices and approve the run and its cap
first. The rubric text in each scenario is for a
human reviewer: mechanical checks catch clear violations, not tone or helpfulness.

## 4. When AI may be called "working"

Only after the live run has passed with the real provider and model that will be deployed, the
results are recorded in `DEVELOPMENT_STATUS.md` with the date, model id and pass count, and a
person has reviewed the replies against the rubrics.
