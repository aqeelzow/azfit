# Div

Div is AZfit's AI coach. This folder is everything Div is: to change how Div thinks, talks or what it may do, you change a file here. The Swift code in `BridgeKit` reads these files at run time; nothing here is compiled.

```
Div/
├── prompts/
│   ├── system.md               who Div is, its rules and voice (every job starts with this)
│   └── jobs/                   one prompt per job, appended after system.md
│       ├── weekly-review.md    every Sunday; the only job that moves calories
│       ├── session-review.md   after each workout: a note and next time's loads
│       ├── estimate-meal.md    photo + words -> items and a calorie range
│       ├── revise-meal.md      the answer to Div's one meal question -> a revised estimate
│       ├── in-workout.md       after each set: the rules for the next set (the phone applies them itself, D-041)
│       └── chat.md             the Div screen
├── schemas/                    the JSON each job must return (one file per job)
├── tools/tools.json            the read tools chat can call (served over MCP), including `search_exercises`
└── evals/                      scenarios with the outcome Div should reach
```

## How a run works

```
phone ──job──▶ Mac bridge ──codex exec──▶ GPT-6.2 Astra (ChatGPT login)
                  ▲     └───claude -p───▶ Claude (Claude login)
                  │                          │
                  └──── answer as JSON ──────┘
```

1. The bridge gets a job: a weekly snapshot, a finished workout, a meal photo or a chat message.
2. AZMath computes the numbers first (trend rate, maintenance, e1RM, top of range), so Div never does arithmetic (D-010).
3. The bridge runs `codex exec` or `claude -p`, whichever account is picked in its menu (ChatGPT by default, D-040), with `system.md` + the job prompt, the job's schema, and the data. Fixed jobs get the data in the prompt; chat looks it up with the read tools instead (D-021).
4. Div answers with a list of changes, each with a one-sentence reason (D-008).
5. The policy in `BridgeKit/Policy` decides each change: **apply** (undoable for 7 days), **propose** (waits for a tap) or **refuse** (breaks a hard limit). Hard limits always win; the person's switches on "What Div knows" choose between apply and propose; structural changes always ask (D-009).

| Job | On ChatGPT | On Claude | Input | Div may change |
|---|---|---|---|---|
| weekly-review | GPT-6.2 Astra | Opus | `WeeklySnapshot` + derived numbers | calories, protein, loads, swaps, moves, volume, deloads |
| session-review | GPT-6.2 Astra | Sonnet | `SessionReport` + derived numbers | next time's load per exercise |
| estimate-meal | GPT-6.2 Astra | Haiku | attached photo, note, plate size, scale weight, similar meals | nothing: it estimates, the person logs |
| revise-meal | GPT-6.2 Astra | Haiku | the previous estimate, Div's question and the answer (no photo) | nothing |
| in-workout | GPT-6.2 Astra | Haiku | the exercise in progress: prescription and sets so far | the next set: keep, fewer reps or less load apply; more load or stopping ask |
| chat | GPT-6.2 Astra | Opus | the conversation, and the exercise in progress when asked mid-workout; data through read tools | meal names, loads, swaps, moves, volume, deloads (never calories or protein) |

The phone doesn't run the in-workout job: a round trip is too slow between sets and needs the Mac. `SetCoach` in AZMath applies the same rules on the phone the moment a set is logged (D-041). The prompt, its evals and `div workout` stay as the written version of those rules and for trying them on a model. If you change a rule in `in-workout.md`, change `SetCoach` and its tests too. During a workout the person can also ask Div anything: that's the chat job, with the exercise in progress as `workout` in the request.

Both run in a private temporary folder with nothing kept afterwards, with the person's own settings, plugins and shell access left out, and on the Mac's own login (never an API key). Codex gets a read-only session with the meal photo attached. Claude Code reads the photo with its Read tool, the only built-in tool it ever gets. Chat gets Div's read tools on both.

## Trying it

```sh
make div                                                    # builds Bridge/.build/debug/div
Bridge/.build/debug/div review Div/evals/weekly-review/recomp.json
Bridge/.build/debug/div session Div/evals/session-review/push-day.json
Bridge/.build/debug/div meal photo.jpg --note "half the rice" --plate 27
Bridge/.build/debug/div revise Div/evals/revise-meal/dressing-yes.json
Bridge/.build/debug/div workout Div/evals/in-workout/reps-dropping.json
Bridge/.build/debug/div chat "Why did my calories go up?"   # uses Div/evals/chat/data.json
Bridge/.build/debug/div serve --pair                        # be the bridge for the iPhone app from Terminal
Bridge/.build/debug/div chat "Should I go to failure?" --workout Div/evals/chat/mid-workout-failure.json
make eval                                                   # every scenario (32, about a minute); make eval JOB=chat for one job
```

Add `--json` for the full result, `--ask-first` to turn off everything Div may do alone. `--account claude` runs any command on Claude instead of ChatGPT (the menu bar app keeps its own choice). Each run uses some of that plan.

## Changing Div

- **A prompt:** edit it, then `make eval`. Every scenario should still pass.
- **A schema:** the Swift types in `AZKit/Sources/AZModel/Div/` must match it. `make test` decodes fixtures and fake answers through them.
- **A limit** (calorie step, load jumps): `Bridge/Sources/BridgeKit/Policy/Limits.swift`, with a test in `Bridge/Tests`.
- **A read tool:** add it to `tools/tools.json` and to `DivTools.swift`. A test checks every tool in the JSON is implemented.
- **A behavior bug:** add a scenario to `evals/` that fails, then fix the prompt until it passes.

Keys are snake_case in JSON and camelCase in Swift. Don't put a digit right after an underscore (`last_7`): it can't round-trip.

Swaps carry `weeks` (1 to 12, or 0 for good) so the original exercise comes back on its own, and moves carry `this_week_only`. Bringing a swap back when it expires is the bridge's job once changes are saved.
