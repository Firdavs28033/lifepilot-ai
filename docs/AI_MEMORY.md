# AI Memory (Phase 06)

Long-term memory is a short list of facts the user wants the coach to keep in mind ("does deep
work best before 11", "prefers a direct coaching style"). **Status:** Implemented and tested
(backend API + mobile memory manager).

## 1. Rules

1. **Off by default.** Memory is used only when the user turned on `memory_enabled` *and*
   permitted the `memory` category.
2. **Nothing is remembered silently.** A memory exists only because the user wrote it, edited
   it, or applied an AI suggestion (`create_memory` proposal) with the Apply button.
3. **Visible, editable, deletable.** Profile → AI coach & privacy lists every memory with its
   origin ("Added by you" / "Suggested by AI, confirmed by you"). Edit, delete and "delete all"
   are immediate. Deletion is a hard delete: the row is gone and never used again.
4. **No sensitive inference.** AI suggestions to remember health, religion, politics, sexuality,
   ethnicity or money details are refused before they become proposals
   (`safety.is_sensitive`, multilingual stems with whole-word matching for short words). What
   the user types themselves is their own choice and is stored as written.
5. **Bounded and expiring.** Types: `preference`, `aspiration`, `working_style`,
   `learning_style`, `challenge`, `coaching_style`, `routine`; content ≤ 500 characters; an
   optional `expires_at` after which the memory is ignored. At most 20 confirmed, unexpired
   memories enter a request.

## 2. Data

`ai_memories`: `id`, `user_id`, `memory_type`, `content`, `source` (`user` | `ai_proposal`),
`confidence` (`stated` for user-written), `user_confirmed`, `created_at`, `updated_at`,
`expires_at`. Deleted with the account (cascade) and included in the account export.

## 3. API

`GET/POST /api/v1/ai/memories`, `PATCH/DELETE /api/v1/ai/memories/{id}`,
`DELETE /api/v1/ai/memories` (all). Every query is scoped by the caller's `user_id`; another
user's memory id answers 404.

## 4. Limits

The sensitive-topic filter is a keyword guard, not a classifier: it can miss paraphrases and
it deliberately errs towards refusing. The evaluation set (`AI_EVALUATION.md`) pins both
refusals and allowed look-alikes ("dinner", "долго").
