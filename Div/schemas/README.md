# Schemas

The JSON each job must return, one file per job. The bridge passes it to `codex exec --output-schema` or `claude -p --json-schema`, so the answer is always JSON the app can read, never prose.

| File | Swift type (AZModel) |
|---|---|
| `weekly-review.json` | `WeeklyReviewOutput` |
| `session-review.json` | `SessionReviewOutput` |
| `estimate-meal.json` | `MealEstimate` |
| `in-workout.json` | `InWorkoutOutput` |
| `chat.json` | `ChatOutput` |

Revising a meal returns `estimate-meal.json` again.

Changes are a list of objects with a `type` (`set_calorie_target`, `set_load`, `set_prescription`, `set_target_rir`, `rename_meal` (chat only), `add_custom_exercise`, `swap_exercise`, `add_exercise` (chat only), `remove_exercise` (chat only), `reorder_exercises` (chat only), `move_session`, `change_volume`, `schedule_deload`, `set_protein_target`), the fields for that type, a `reason` and `evidence` (`Proposal` in Swift). Chat's schema leaves out the calorie and protein types. See docs/decisions.md D-008 and D-021.
