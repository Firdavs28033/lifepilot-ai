# AI Privacy (Phase 06)

This describes what the Phase 06 code does. It is not a compliance statement: no GDPR or other
assessment has been made.

## 1. Opt-in

* AI is off for every account until the user accepts the consent screen (version
  `2026-11-ai-1`). The screen states what AI does, that selected data goes to an external AI
  provider for each answer, what is stored and for how long, and how to turn it off.
* Each data category is a separate switch (`AI_CONTEXT_BUILDER.md` §2); memory is off by default.
* A new consent version requires accepting again; until then AI requests answer
  `403 ai_consent_required`.
* Guest mode has no AI: guest data never leaves the device.
* Turning AI off (Profile → AI coach & privacy → Turn off) stops all AI requests at once.
  Consent and categories are checked when each request starts; a request already sent to the
  provider finishes.

## 2. What is sent to the provider

Only the minimal, consent-filtered context of one request (`AI_CONTEXT_BUILDER.md`), the user's
message and up to 12 earlier messages of that conversation if permitted. Never: email address,
account or device identifiers, tokens, task notes, other users' data. Requests come from the
backend; the mobile app never talks to a provider and holds no AI credentials.

## 3. What LifePilot stores

| Data | Table | Kept until |
|------|-------|-----------|
| Preferences and consent (version, time) | `ai_preferences` | account deletion |
| Conversations and messages | `ai_conversations`, `ai_messages` | the user deletes the conversation, or the account |
| Reviews (snapshot, generated text, reflection) | `ai_reviews` | account deletion |
| Suggestions and their outcome | `ai_action_proposals` | account deletion |
| Memories | `ai_memories` | the user deletes them (hard delete), or the account |
| Usage events (counts, tokens, cost, status, latency; no content) | `ai_usage_events` | kept for accounting with `user_id` cleared on account deletion; retention job deferred |

The account export (`lifepilot.account-export.v3`) contains an `ai` section with preferences,
conversations, memories, reviews and suggestions. Deleting the account deletes all of it
(cascade), except usage events, which lose their link to the user.

## 4. At the provider

Copies of requests held by the AI provider follow the provider's own retention terms.
LifePilot does not delete them and does not claim to; this must be checked against the
provider's actual terms before launch (`AI_PROVIDER_SETUP.md` §4 step 5).

## 5. Logging

Operational logs carry feature, status, token counts and latency only: no prompts, replies,
memories, titles, email addresses or keys.
