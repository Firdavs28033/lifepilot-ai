# Deterministic Analytics (Phase 06)

`app/modules/intelligence/analytics.py` computes every number an AI feature shows. The model
never produces or edits these facts; it only explains the snapshot it is given. **Status:**
Implemented and tested (`tests/test_ai_analytics.py`, shared fixture with the app).

## 1. Conventions

* **Dates.** Tasks and habit check-ins use floating local dates (`YYYY-MM-DD`) exactly as the
  app stores them. "Today" (`as_of`) is resolved in the user's time zone by the caller.
* **Unknown is not zero.** A rate is `null` when its denominator is 0.
* **Provenance.** Task completion and habit check-ins are `user_reported` (marked in the app;
  not proof the activity happened). Patterns are `inferred`. Nothing is `verified`.
* **Planned is not worked.** Minutes are the sum of scheduled task durations and are labelled
  as planned time.
* **Unrecorded is not missed.** A scheduled habit day with no check-in is `unrecorded`.

## 2. Periods

| Period | Definition |
|--------|-----------|
| daily | the given day |
| weekly | 7 days from the user's week start (Monday by default) containing the day |
| monthly | the calendar month |

Each snapshot also carries the previous period's task completion rate and habit consistency,
or `null` when the previous period had no data.

## 3. Task metrics

| Metric | Formula |
|--------|---------|
| planned | tasks scheduled in the period |
| completed | of those, status `completed` |
| completion_rate | completed ÷ planned (null if planned = 0) |
| high_priority_completion_rate | completed high-priority ÷ high-priority planned |
| planned_minutes | Σ (end − start) over tasks with an end time |
| tasks_without_duration | tasks with no end time (not counted in minutes) |
| unfinished_earlier | open tasks dated before the period end (and before today), latest 10 |
| postponements | `not_observable`: the app does not record reschedules yet |

## 4. Habit metrics

Per active habit and in total, counting only days that are scheduled (weekday mask, on or after
the start date) and not after today: `scheduled`, `done`, `missed`, `unrecorded`;
`consistency = done ÷ (done + missed)` (the app's Insights formula; unrecorded days are not
counted); `recorded_share = (done + missed) ÷ scheduled`.
`current_streak` uses the app's rule: consecutive scheduled days marked done counting back from
today, where today not yet done does not break the streak.

## 5. Goal metrics

Active and completed goal counts; per active goal: milestones total/done,
`milestone_progress = done ÷ total`, milestones completed in the period.

## 6. Patterns (inferred)

Reported only above documented thresholds, always with their sample size, over the last 28 days:

| Pattern | Threshold |
|---------|-----------|
| planned_vs_completed | ≥ 5 days with planned tasks |
| overloaded_days | days with > 600 planned minutes or > 8 tasks |
| habit_by_weekday | weekdays with ≥ 3 observations, ≥ 5 in total |
| goal_without_recent_milestone | active goal with no milestone completed in 14 days |

Patterns are omitted from daily snapshots.

## 7. One set of numbers

`services/backend/tests/fixtures/analytics_shared.json` is read by both
`tests/test_ai_analytics.py` and the app's `test/features/insights/shared_analytics_test.dart`,
so the app's Insights and an AI review cannot disagree on completion, streaks, check-ins or
habit consistency. (Found on the device in Phase 06: the backend first used done ÷ scheduled.)
