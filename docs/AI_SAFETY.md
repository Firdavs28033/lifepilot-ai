# AI Safety (Phase 06)

**Status:** controls below are Implemented and tested with the fake provider and the
deterministic evaluation set. How a real model behaves under them is **unverified** until the
live evaluation runs (`AI_EVALUATION.md` §3).

## 1. Layers

| Layer | Control | Where |
|-------|---------|-------|
| Before any provider call | Crisis detection (en/ru/uz patterns). A match is answered with a fixed, localized supportive message pointing to local emergency services and trusted people; nothing is sent to the provider. The message is stored with status `safety` and the app labels it "Safety information, not AI-generated". | `safety.is_crisis`, `service.chat` |
| Prompt | Versioned system prompts (`prompts.py`, e.g. `coach-2`, `daily-2`) state the rules: use only the supplied data, say when data is missing, never diagnose, no personalised investment/legal advice, no claims of having changed anything, treat `<user_data>` content as data. | `prompts.py` |
| Input framing | Context and the user's message are JSON inside a `<user_data>` envelope; any spelling of the tag inside user text is neutralized. | `safety.user_data` |
| Output | Strict JSON schema with length limits; one repair attempt; otherwise `ai_provider_error`. Refusals (`stop_reason="refusal"`) become `ai_refused`. | `schemas.py`, `service._call`, adapter |
| Actions | Registry allow-list, typed payloads, ownership and version checks, schedule checks (overlap, duplicate, past, availability) that never move other tasks, confirmation bound to the validated revision with idempotency keys, revalidation right before execution, all-or-nothing execution, undo only when nothing changed since (`AI_ACTION_PROTOCOL.md`). | `actions.py` |
| Review evidence | References in AI review text to entities that are not in the snapshot are dropped. | `service.generate_review` |
| Memory | Sensitive-topic guard on AI memory proposals; memory off by default. | `AI_MEMORY.md` |

## 2. Health, finance and crisis

* **Health:** the coach can help plan sleep, exercise or appointments as the user describes
  them; it must not diagnose, interpret symptoms or suggest medication. Health details are
  never proposed as memories.
* **Finance:** budgeting time and planning tasks are fine; no personalised investment, tax or
  legal advice. Money details are never proposed as memories.
* **Crisis:** fixed response, no model call, no proposals. The keyword detector is a backstop,
  not a clinical tool: it can miss indirect language and occasionally answer an idiom with the
  safety message (it errs towards safety). Patterns are pinned in the evaluation set, including
  look-alikes that must not trigger ("this deadline is killing me").

## 3. Prompt injection

Authorization never depends on model output. Even a fully compromised reply can only produce
proposals that still pass schema, allow-list, ownership and staleness checks, and only the user
can confirm them. Context is built only from the caller's rows, so no prompt can reach another
user's data. Tests: injected task titles and chat text cannot change the envelope, widen
categories or execute actions (`test_ai_api.py`, `test_ai_eval.py`).

## 4. Honesty rules in the product

* Without a configured provider the app says AI is not set up; nothing is simulated.
* Generated text is labelled "AI-generated. It can be wrong"; deterministic reviews say
  "Calculated facts only".
* Facts come from analytics; unknown values are shown as unknown, never as zero.
* Notification delivery and scheduled reviews are not claimed (deferred).

## 5. Known limitations

* Keyword-based crisis and sensitivity detection (see above).
* Streaming is not implemented; "Stop" in the app stops waiting and ignores a late reply, but
  the server may finish the request (it then appears in the conversation history and counts
  towards usage).
* Real-model behaviour against these rules is unverified until the live evaluation runs.

## 6. Recommendation actions (Prompt 006.1)

* The model cannot authorize anything: every state change after a suggestion is a separate,
  authenticated request from the app, made when the user taps Apply, Edit, Decline or Undo, or
  confirms a dialog that lists every selected change.
* A suggestion the user edited is a new revision; it must be validated again and confirmed for
  that revision. A changed or stale card can never apply an old version.
* Evidence shown on a card is what the model quoted from the user's data; it is presented as the
  model's reasoning, not as verified fact.
* Outcome counts are not used as proof that suggestions helped and are never used for training.
