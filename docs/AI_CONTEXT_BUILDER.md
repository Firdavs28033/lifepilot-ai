# Personal Context Builder (Phase 06)

`app/modules/intelligence/context.py` builds the only personal data an AI request ever contains.
**Status:** Implemented and tested (`tests/test_ai_api.py`, fake provider).

## 1. Guarantees (enforced in code, not in prompts)

| Guarantee | How |
|-----------|-----|
| Only the caller's data | `PersonalContextBuilder(db, user_id, prefs)` is created with the `user_id` from `current_principal`; every query (`SyncService` export, memories) is scoped by it. Test: another user's task titles never appear in a request. |
| Only permitted categories | Categories the user switched off are never loaded (`allows()`); not just hidden from the prompt. Tests: revoked categories in chat and in reviews. |
| Bounded size | Lists capped (25 tasks, 10 unfinished earlier, 10 goals × 8 milestones, 15 habits, 20 memories); free text cut at 200 characters; `_fit` shrinks the longest lists until the JSON fits the character budget (`AI_MAX_INPUT_TOKENS × 1.5`, leaving room for instructions and history). |
| Minimal content | Task notes are never included. Ids are included only so proposals can reference entities. |
| Provenance on every section | `user_reported` (tasks, goals, habits, check-ins, preferences and confirmed memories), `inferred` (patterns). Nothing is labelled `verified`: LifePilot has no verified activity sources yet; anything absent is `unknown`, never assumed. |
| Freshness | The bundle carries the server revision and time of the last synced change, plus a note that changes not yet synced from a device are not visible. |
| Injection resistance | The bundle and the user's message are each wrapped in a `<user_data>` envelope; any spelling of the tag inside user text is neutralized (`safety.user_data`). The system prompt tells the model to treat envelope content as data. Authorization never depends on this. |

## 2. Categories

| Category (`permitted_categories`) | Loaded | Default at consent |
|-----------------------------------|--------|--------------------|
| `tasks` | upcoming and unfinished earlier tasks; weekly task metrics | on |
| `goals` | active goals with milestones | on |
| `habits` | active habits with this week's check-in counts and streaks | on |
| `preferences` | coaching style | on |
| `conversation_history` | last 12 messages of the current conversation | on |
| `memory` | confirmed, unexpired memories (also needs `memory_enabled`) | **off** |

Guest workspaces are never on the server, so they can never reach the builder.

## 3. Purposes

`build(purpose, as_of, budget_chars)` with purpose `chat`, `review`, `planning` or `goal`.
Reviews and briefings additionally receive the deterministic analytics snapshot
(`AI_ANALYTICS.md`) filtered to the permitted categories. `as_of` is "today" in the user's time
zone (the app sends its UTC offset; UTC otherwise).

## 4. Not included, ever

Email address, account ids, device and session data, tokens, other users' data, task notes,
deleted rows (tombstones), and anything from categories the user has not permitted.
