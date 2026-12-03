# AZfit decisions

The product spec is [product-brief.html](product-brief.html) (Aqeel, v0.2). The approved UI is in [design/](../design/README.md). This file has two parts: what we are building, and the decisions behind how. When a decision changes, add a new entry that supersedes the old one instead of rewriting history.

Status: **Accepted**, **Open** (needs Aqeel), or **Superseded by D-xxx**.

---

## Part 1. Features

Grouped the way the app is. "v1" is what the first TestFlight build needs; "later" is in the brief but can wait.

### Onboarding
| Feature | Notes | When |
|---|---|---|
| Goal: lose fat, build muscle, get stronger, feel healthier | Sets protein g/kg and the starting deficit or surplus | v1 |
| Training days, session length, equipment, injuries | Div drafts a four-week block from this | v1 |
| Kidney disease question | If yes, protein is doctor-set and Div never changes it | v1 |
| Pair the bridge | QR code on the Mac, scan with the phone, bridge checks `claude` is signed in | v1 |
| Apple Health consent, per category | See D-016 | v1 |
| Baseline weigh-in and scan | | v1 |

### Train
| Feature | Notes | When |
|---|---|---|
| Exercise library, fully tagged | Muscles with involvement weights, pattern, equipment, joint stress, fatigue cost | v1 |
| Live workout logging | Weight, reps, RIR per set (RPE accepted and converted), warm-ups calculated, rest timer | v1 |
| e1RM per lift | `w × (1 + (reps + RIR) / 30)` | v1 |
| Effective sets per muscle per week | RIR ≤ 4, weighted by involvement, against MEV and MRV landmarks | v1 |
| Fatigue and readiness per muscle | Per-muscle decay, adjusted by sleep and soreness | v1 |
| Skipped sessions are gaps, never deleted | Detraining: after ~2 weeks off, start lighter and build back | v1 |
| Overreaching detection | e1RM falling at the same RIR over 2+ sessions, plus sleep and soreness | v1 |
| Muscle map | Heat map of this week's volume | v1 |
| Build or swap a workout by hand | Library with search and filters | v1 |

### Eat
| Feature | Notes | When |
|---|---|---|
| Snap a meal | Photo, plus optional words and plate weight. Estimate with a range | v1 |
| Context ladder | Photo only is wide; words narrow it; depth volume narrower; plate weight narrowest | v1 photo + words, later depth |
| Favorites | Same meal logs the same number every time (consistency over accuracy) | v1 |
| Protein as the daily target, shown as a bar | g/kg by goal, goal weight if body fat is high. See D-013 | v1 |
| Day completeness | "That's everything" tap on Eat. Unmarked days never count (D-036) | v1 |
| Calorie calibration loop | Weekly, deterministic. See D-010 | v1 |
| "Why 2,350?" | The math behind any calorie change, with undo | v1 |
| Food depth scan (LiDAR, or ARKit sweep on base iPhones) | Volume helps, density still comes from the description | later |

### Body
| Feature | Notes | When |
|---|---|---|
| Daily weigh-in and trend weight | EWMA, ~10% per weigh-in | v1 |
| Tape measurements | Weekly waist check | v1 |
| Body scan, LiDAR (Pro) | One continuous turn, four key frames, circumferences and a body fat range | later |
| Progress model (base iPhones) | Vision silhouettes fitted to a body model. No body fat number | later |
| Progress view | Weight, waist and e1RM read together | v1 |

### Div
| Feature | Notes | When |
|---|---|---|
| Session review | After each workout, a one-line note and in-session tweaks | v1 |
| Sunday review | The only job that moves calories | v1 |
| Chat | Ask why anything changed, report pain, ask for changes | v1 |
| Voice | Talk to Div hands-free mid-workout | later |
| Div's log | Every change with its reason, undoable for 7 days | v1 |
| What Div knows | Memories and autonomy switches | v1 |
| Questions instead of guesses | "Did Thursday's dinner slip through?" | v1 |

### Apple Health
| Reads | Used for | When |
|---|---|---|
| Steps, active energy | Explains maintenance shifts. Never added back as calories | v1 |
| Sleep | Readiness | v1 |
| Resting HR, HRV | Against a 30-day baseline | later |
| Workouts from other apps | Counted as fatigue | v1 |
| Weight, body fat from a smart scale | Straight into trend weight | v1 |
| Cycle tracking | Compare weigh-ins phase to phase | later |

Writes back: strength sessions, food (energy and macros), weigh-ins, waist and body fat.

### Bridge (Mac)
| Feature | Notes | When |
|---|---|---|
| Menu bar app | Phone, Claude and queue status. Pair a phone | v1 |
| Runs Div jobs with `claude -p` | See D-007 | v1 |
| MCP read tools | Served from its copy of the data | v1 |
| Scheduled reviews | Sunday review even if the phone is asleep | v1 |
| Job queue | Phone queues offline, bridge drains when reachable | v1 |

### Not doing
No AZfit cloud or accounts. No social feed. No streaks, badges or guilt notifications. No exercise calories added back. No ads.

---

## Part 2. Decision log

### D-001 Native Swift and SwiftUI, not Expo
**Accepted.** The core of the app is HealthKit background delivery, LiDAR and ARKit capture, a camera pipeline, Bonjour to the Mac, and a menu bar app on the Mac. All of these are first-class in Swift and wrappers or native modules in Expo. We also need a macOS app (the bridge), which SwiftUI gives us from the same code. The cost is no Android; the product is iPhone plus Mac by design (LiDAR, Apple Health, a Mac running Claude Code).

### D-002 iOS 26 and macOS 26 minimum
**Accepted.** We are starting in late 2026 with no installed base. The newest OS gives us `@Observable`, Swift 6 concurrency defaults, the current SwiftUI and Swift Testing without back-deployment code. Revisit only if testers are stuck on 18.

### D-003 Repo layout: app shells plus local Swift packages
**Accepted.**
```
App/       iPhone app (thin: views and app wiring)
Bridge/    BridgeKit package + App/ (the Mac menu bar shell)
AZKit/     shared packages: AZModel, AZMath, AZStore, AZSync
Div/       everything about the agent: prompts, tools, schema, evals
design/    the approved screens as HTML
docs/      brief, decisions, architecture
```
Logic lives in packages so it builds and tests with plain `swift test`, on any Mac, in CI, without a simulator. The app targets stay thin. Div gets its own top-level folder because its prompts and schemas are the product as much as the Swift is, and the people tuning Div should not have to dig through app code. See [architecture.md](architecture.md).

### D-004 XcodeGen, project file not checked in
**Accepted.** `project.yml` is the source of truth; `make gen` writes `AZfit.xcodeproj`. No merge conflicts in `project.pbxproj`, and settings are reviewable in plain text. Generated files (`*.xcodeproj`, `App/Info.plist`, entitlements) are git-ignored. Never edit them; change `project.yml`.

### D-005 SQLite through GRDB, not SwiftData or Core Data
**Accepted.** We need a sync log, explicit migrations, the same database on iOS and macOS, raw SQL for the analytics (weekly volume, complete-day windows) and tests against an in-memory database. GRDB does all of that and is predictable. SwiftData hides the schema and has no story for syncing to our own bridge. Snake_case columns, one `v1` migration until the first TestFlight, then additive migrations only.

### D-006 No cloud. Phone and Mac sync over the local network or Tailscale
**Accepted.** From the brief: no AZfit accounts to breach. The phone is the source of truth for what the user logs; the bridge keeps a copy so Div can read it. Every write goes into `sync_log` with a monotonic sequence, and peers exchange rows after the last sequence they saw (`AZSync`, wire version 1). Discovery is Bonjour (`_azfit-bridge._tcp`); pairing is a QR code with a shared key. Tailscale works because it is just another network.

### D-007 Bring your own Claude through `claude -p`
**Accepted.** The bridge shells out to the user's own Claude Code CLI:
```
claude -p <prompt> --model <opus|sonnet|haiku> --output-format json --json-schema <schema>
  --system-prompt-file <file> --mcp-config <file> --strict-mcp-config --tools ""
  --setting-sources "" --no-session-persistence
```
Tried by hand on 2026-11-22; the answer is in `structured_output` of the JSON envelope. No API keys to manage, no markup, and the user's data only goes to their own account. `--tools ""` and `--strict-mcp-config` mean Div sees only our read tools, nothing on the user's machine. `--setting-sources ""` keeps the user's personal Claude settings out of Div's runs. The bridge is not sandboxed because it must run the user's CLI; it is hardened-runtime signed.

### D-008 Div returns the whole diff; it has no tools that write
**Accepted** (reads changed by D-021). The brief lists write tools (`set_prescription`, `swap_exercise`, ...). We keep those names but they are entries in the `changes` array of one JSON result (a schema in `Div/schemas/`), not tool calls. Div reads through MCP tools, thinks, and returns everything at the end. Why: a run that dies halfway changes nothing; the batch is checked by the policy and applied in one transaction; evals compare JSON; there is no way for a prompt injection in a meal note to make a tool call that changes data.

### D-009 Autonomy is enforced in code, not in the prompt
**Accepted.** A policy in Swift decides every action: apply (undoable for 7 days), propose (waits for a tap), ask, or refuse. The prompt explains the rules so Div proposes sensible things, but the code is what actually gates them, and it should have tests. Hard rules that no setting can change: Div never logs food, never decides a day was partial (it asks), never goes below the calorie floor, never touches doctor-set protein, and structural changes (add volume, deload, new workout, macros) are always proposals.

### D-010 Calorie math is deterministic Swift, not model judgment
**Accepted.** AZMath implements the brief's rules exactly: trend weight (EWMA α 0.1), implied maintenance from complete days only (min 10 in a 14 to 21 day window), ±0.15 kg/week tolerance, two weeks off target before moving ("watching" after one), 100 to 200 kcal steps rounded to 50, at most one change per 14 days, losing over 1% of body weight a week skips the wait, known water events hold. Div gets the decision through a read tool and explains it; it may propose a different number only with a reason, and the policy still applies. Same numbers in, same answer out, testable.

### D-011 The agent is called Div
**Accepted.** Renamed from "Arnie" (and "Spark", the mascot sketch) on 2026-11-22. Code, prompts and the design folder say Div. The published canvas artifact still says Arnie.

### D-012 Autonomy defaults
**Accepted** (Aqeel, 2026-11-25). Routine progression (load, reps) applies on its own. Swapping an exercise asks first. Every calorie change asks first, whatever its size, so the calorie switch on "What Div knows" goes away. Moving a session wasn't decided and stays as the design has it (applies, undo for 7 days). Not yet in the policy code: `Autonomy.standard` still has the design's all-on defaults.

### D-013 Design rules are product rules
**Accepted.** From the approved design: no yellow, no circles (no dots, rings or round crops; icons and Div's eyes excepted), no emoji, no em dashes, lavender plus the Div mark means "Div changed this". The brief's "protein ring" is therefore a **bar**. Every change shows what, before and after, why, and a way out. These apply to SwiftUI code as much as to the HTML.

### D-014 Swift Testing everywhere
**Accepted.** `import Testing`, `@Test`, `#expect`. On a Mac with only the Command Line Tools (no Xcode), `swift test` needs extra framework flags; `make test` adds them automatically. CI uses Xcode and needs nothing extra.

### D-015 Div evals run in BridgeKit
**Accepted, built** (`DivEvals`, run with `make eval`). Scenarios live in `Div/evals/` (state + job + expected outcome). The runner belongs in BridgeKit because it needs the real `claude -p` path, the MCP read tools and the policy. It checks outcomes (which actions, which verdicts, no forbidden actions), not wording. Run before changing a prompt; add a scenario for every behavior bug.

### D-016 Apple Health consent per category, and a separate consent for Claude
**Accepted.** Each Health category is its own switch. Reading Health into AZfit and sending it to Claude are separate consents (Apple requires explicit consent before health data goes to a third party, the user's own Claude account included). Until the second one is given, Health read tools return `not_shared` and Div works without them. Images (meal photos, scans) never go to Div except a meal photo for its own estimate.

### D-017 Calorie floor per person
**Accepted** (Aqeel, 2026-11-25). Each person gets their own floor, worked out from their profile (for example from BMR), instead of a fixed 1,200. Div refuses anything below it. The formula is still to choose.

### D-018 Model per job
**Accepted.** Weekly review and chat: Opus (reasoning over many signals). Session review: Sonnet (frequent, narrow). Meal estimate: Haiku (fast, cheap, one image). Added 2026-11-23: revising a meal and the in-workout set tweak also run on Haiku, because they're narrow and the person is waiting (mid-workout, between sets).

### D-019 UUIDs stored as lowercase text
**Accepted.** Readable in the SQLite shell, stable across platforms, and the same string Div sees in tool results and returns in actions. In GRDB, set this with `databaseUUIDEncodingStrategy`.

### D-020 Figtree, bundled
**Accepted.** The design's typeface, under the SIL Open Font License (`App/Resources/Fonts/OFL.txt`). One variable font file covers every weight.

---

### D-021 Fixed jobs get a snapshot; chat looks things up
**Accepted** (Aqeel, 2026-11-23). Supersedes the "reads through MCP tools" part of D-008. The weekly review, session review and meal estimate get exactly the data they need in the prompt (a `WeeklySnapshot`, a `SessionReport`, a photo) plus the numbers AZMath derived from it. One model turn, so they're faster, use less of the person's plan, and evals are repeatable: the same fixture always shows Div the same data. Chat can't know in advance what it will be asked, so it gets six read tools (`Div/tools/tools.json`) served by the bridge over MCP (`DivToolServer`, started by Claude Code as `div tools`). Chat can't change calories or protein (only the weekly review does, from two weeks of data); its schema leaves them out and the policy refuses them anyway. Today the tools answer from a `DivData` file the bridge writes per run; with sync they'll read the bridge's copy of the database.

### D-022 The agent is Swift; the Node prototype is gone
**Accepted** (Aqeel, 2026-11-23). The first bridge was Node (branch `bridge`, before this). It was ported so the app and the bridge share one model and one set of formulas: types in `AZModel`, formulas in `AZMath`, the `claude -p` runner, policy, read tools and evals in `BridgeKit`, and a `div` command line (`Bridge/Sources/DivCLI`) for running jobs and evals by hand. The policy's verdicts are D-009's: `apply`, `propose` (ask first) and `refuse`. Autonomy is a value passed to the policy (`Autonomy`, the three switches on "What Div knows"); it defaults to the design's (all on) until D-012 is settled. The Node version's HTTP server and QR pairing weren't ported: phone-to-bridge transport belongs with sync (D-006).

### D-023 Pairing is TLS with a pre-shared key from a QR code
**Accepted** (Aqeel, 2026-11-24). Implements D-006's pairing. "Pair a phone" on the bridge makes a `PairingCode`: the bridge's ID and name, a pairing ID, 32 random bytes, and an address for when Bonjour can't help (Tailscale). It shows as a QR code and as text (`azfit-pair:...`, base64url JSON), which is also a link: scanning it with the Camera app opens AZfit and pairs. Every connection is TLS 1.2 with that key as the pre-shared key (`ChannelSecurity`), so only a paired phone gets past the handshake and the traffic is encrypted, with no certificates or accounts. A code expires after 15 minutes if unused; "Forget" on the bridge removes a phone's key. The phone keeps its code in the Keychain (this device only); the bridge keeps keys in `~/Library/Application Support/AZfit Bridge/pairings.json`, mode 600. The phone finds the bridge with Bonjour (`_azfit-bridge._tcp`, TXT `id` = bridge ID), tries the code's address if that fails, and reconnects while the app is open. Messages are length-prefixed JSON (`AZSync.Message`): hello, status (Claude signed in or not), request and response. Only chat goes over it so far, and until sync exists the bridge answers chat from the sample person in `Div/evals/chat/data.json`.

### D-024 Several phones per bridge
**Accepted** (Aqeel, 2026-11-25). One Mac can serve several people (a couple sharing a Mac). Every record the bridge keeps says whose it is, and Div only ever sees one person's data per job.

### D-025 Muscles are grouped
**Accepted** (Aqeel, 2026-11-25). Screens show muscle groups (Shoulders, Legs, ...). Tapping one opens the muscles inside it (front, side and rear delts). Exercises, volume and fatigue are tracked per muscle and added up per group. The draft list is `docs/library/review.md`.

### D-026 Three unit systems
**Accepted** (Aqeel, 2026-11-25). Canadian (kg or lb for lifts, lb for body weight, cm for tape, kcal), American (lb, in) and British (kg for lifts, stone and lb for body weight, cm). Everything is stored metric and converted for display.

### D-027 Food logging has barcode scanning
**Accepted** (Aqeel, 2026-11-25). Packaged food is logged by scanning its barcode, alongside photos and favourites. Which food database answers the barcode is still to choose (Open Food Facts is free and covers Canada, the US and the UK).

### D-028 Plans start from a template
**Accepted** (Aqeel, 2026-11-25). Onboarding picks a template from the goal and training days (for example Upper/Lower for 4 days). Div can change it afterwards through the usual changes and policy. The person picks which weekdays to train on (2 to 6 of them); choosing a number first fills in the usual days for it (`PlanTemplate.trainingWeekdays`), and the sessions go on the picked days in order.

### D-029 A starting target without sex
**Accepted** (Aqeel, 2026-11-25). Onboarding doesn't require sex. When it's missing, the starting calorie target uses Mifflin-St Jeor with the midpoint of the male and female constants (-78), so everyone who gives height, age and weight gets a target. The floor stays at 1,200 (D-017). The Sunday review corrects the start from the scale either way (D-010).

### D-030 Div reviews every finished workout
**Accepted** (Aqeel, 2026-11-25). Finish asks the bridge for a session review once the workout has synced. The bridge builds the `SessionReport` from its copy of the data (prescription from the plan, sets as logged, best e1RM from earlier sessions), Div writes a note and next time's loads, and `SessionPolicy` decides each load as usual. The note is saved on the workout (`div_note`) and shows on Home. A workout's first review sets any missing planned load to what was lifted, so loads start from reality. The workout screen asks for RIR on every set (0 to 4+, starting at 2 or the last set's answer). Sets logged before that have no RIR, and nothing is assumed for them: their e1RM counts the reps done alone, average RIR covers only sets that recorded one, and Div is told when it's missing. If the Mac is away, the review runs when it's back; each workout is tried once per app launch so a failing review can't keep spending the person's Claude usage.

### D-031 The bridge runs the Sunday review on its own
**Accepted** (Aqeel, 2026-11-25). From 6 pm Sunday until the end of Tuesday the bridge reviews every person whose week has no review yet, checking at launch and hourly, so a Mac asleep on Sunday catches up. People who joined less than 7 days before that Sunday are skipped. The summary and questions are saved as a `week_review` row and show in Div's log; changes go through `ChangePolicy` as `DivChange`s. Until the phone can mark a day as everything eaten, a food day counts as complete at 60% of the target or more. Recovery (sleep, HRV, steps) is left out until Health is read, so Div won't deload on recovery grounds. `div weekly` runs it on demand.

### D-032 Meals, weigh-ins and the person's own changes are logged on the phone
**Proposed** (bridge PR, 2026-11-25).
- **Photo estimates.** A meal photo is shrunk on the phone (`PhotoPrep`) and sent to the bridge as `estimateMeal`, along with the meal's time and the person's recent meals so Div can match a usual. A follow-up answer goes as `reviseMeal`, and a weight on the scale as a second `estimateMeal` with `foodWeightG`. The bridge saves nothing. The phone logs the meal only when the person taps Log, with code-computed totals and the estimate's range. A library photo keeps the time it was taken (EXIF), so a late log lands on the right day.
- **Typed meals and repeats.** A typed meal is checked by `MealMath.typed`. "Log again" (Quick add and Eat) makes a new row from an earlier meal (`Meal.again`), source `favorite`. Removing a meal sets `removed`; the row stays.
- **Weigh-ins and measurements.** These are saved as entered, metric, from the person's units. Implausible values are refused, not clamped.
- **The person's own swaps.** These change the plan for good with no `DivChange`, because the person made them. Swapping back clears `swapped_from`. Div's swaps keep their reason and Undo on the exercise screen.
- **Autonomy switches.** Div's memory screen saves these to `Profile.autonomy` (D-009, D-012). Calories always ask, and filling in unlogged food is never allowed. A memory the person forgets is deleted, because memories are Div's notes and not the person's logs.
- **Body scan.** The scan screen stays a still frame until LiDAR is built (open question 3). Measurements come from the tape.

### D-033 Any session this week can be started on any day
**Accepted** (Aqeel, 2026-11-26). Every planned session this week opens from the Train tab (its day in the week strip, or its row) and has a Start button, not only today's. A session done on another day is logged for the day it was done, and its planned day shows as done in the week strip, because the plan is a week of sessions more than a fixed calendar. Today's card stays until today's own session is finished, so doing Saturday's session early doesn't hide Thursday's. The week strip marks each day with a session, and swiping it moves week to week, from the week the person joined to 8 weeks ahead. Other weeks are for looking: they show the current plan and what was done, and only this week's sessions can be started. A move by Div lasts only the week it was made for.

### D-034 Onboarding shows the starting target, and weight comes from Apple Health
**Accepted** (Aqeel, 2026-11-26). Onboarding has five steps: goal, days, about you, the starting target, connect. The target step shows the working from `Targets.startingBreakdown` (resting burn, × 1.5, the goal's daily adjustment, rounding and the floor) and the macros, the same numbers saved when onboarding finishes. Height is picked on feet and inches wheels and weight is typed. Apple Health is read only, for body weight: once connected from the weigh-in screen, the last 90 days come in as weigh-ins (source `health`) each time the app opens, keyed by the Health sample's ID so nothing comes in twice. AZfit doesn't write weigh-ins to Health, so its own entries can't come back as duplicates. A typed weigh-in has a date and time, now by default.

### D-035 Food is logged to meals, from a food database, a barcode or your own foods
**Accepted** (Aqeel, 2026-11-26). Settles D-027's database: Open Food Facts.

- Eat groups the day into Breakfast, Lunch, Dinner and Snacks, each with its own Add. A meal row keeps its `slot`; rows logged before slots existed fall into the meal of their time. A logged food can be moved to another meal.
- Add food searches the person's own foods and Open Food Facts (free, open, no account). Only the search words or barcode leave the phone. Search is one request, limited to English names and to foods sold in Canada, the US, the UK, Australia, Ireland and New Zealand (the whole world when fewer than 5 match). A food's full label is read only when it's opened, and kept for the session, because the database limits requests per phone.
- Barcodes scan with VisionKit's live scanner, or can be typed. A barcode the database doesn't know offers Create food with it attached, so the next scan finds that food.
- Custom foods are per serving and stay on the phone (`custom_food`, not synced). Quick add (the old "Describe food") still types calories and macros in.
- Micronutrients come from label data only (12 of them, US daily values, sugar, saturated fat, sodium and cholesterol as limits). Quick add and photo meals carry none, and Eat says how many of the day's foods did.
- Water is counted in 250 ml glasses against 35 ml per kg (1.5 to 4.5 L, 2 L without a weight). `water_log` syncs; a removed glass stays, marked removed.
- Apple Health: connecting or tapping Sync reads every weight Health has; opening the app reads the last 90 days for new ones. Weigh-ins in AZfit are never dropped.

### D-036 Complete days are marked, and a set without RIR assumes nothing
**Accepted** (Aqeel, 2026-11-26).
- Only days the person marks "That's everything" (Eat) count as complete in the weekly calorie review. The earlier stand-in (a day with 60% of the target logged counted) is gone: a partly logged day reads as eating less and would push calories the wrong way. Undo clears the mark.
- A set logged without RIR keeps none. Its e1RM counts the reps done alone, average RIR covers only sets that recorded one, and Div gets no `rir` / `avg_rir` for it, with prompts saying so. The plan's target RIR of 2 stays: it's a target, not a guess about a set. The RIR picker still starts on 2.
- Div's settings ("What Div knows") show the Mac's status, with Pair when unpaired and Re-pair when the link is broken. Re-pair forgets the phone's pairing and opens the pairing steps; the Mac keeps data by person, so logs and memories carry on.

### D-037 The person can set their own targets, and Div weighs in
**Accepted** (Aqeel, 2026-11-26).
- The targets screen shows calories, protein, carbs and fat in grams, water, and the micronutrient daily values (fixed US values, read only).
- "Change" sets calories, protein (typed in grams, kept per kg so it follows the scale), fat and water. Carbs are what's left. Only impossible numbers are refused (`Targets.problems`); low or unusual ones are saved, because it's the person's call. A second change on the same day replaces that day's target.
- Saving sends Div the change in chat as the person's message (with their reason, if they gave one). Div's chat prompt says to ask why when no reason was given, give its honest read with the numbers (implied rate, protein per kg, calorie floor, water) and one piece of advice, and never argue it back. Chat still can't change calories or protein (D-021). Without the Mac, the targets save and Div isn't asked.
- Div's own calorie changes keep the person's fat and water. `get_profile` now says who set the targets and the calories before.

### D-038 The workout runs as a strip and a Live Activity until the person ends it
**Accepted** (Aqeel, 2026-11-27).
- Leaving the workout screen keeps it going: a strip under the status bar, on every screen, shows the workout clock, the exercise up next, the sets done and the rest countdown. Tapping it returns to the workout. The strip is hidden on the workout screen itself.
- The same state is a Live Activity (Lock Screen and Dynamic Island). Its clocks are drawn by the system from dates, so they keep counting in the background. The app pushes updates when a set is logged, the rest starts or ends, or the rest is changed.
- Only the X ends it: a confirmation, then the workout is finished with what was logged, and the timers stop. A workout still open from today or yesterday comes back when the app opens.
- Shared types live in `App/Shared`, drawn by the `AZfitWidgets` extension.

### D-039 The app opens with the accent colour, then Div says hello

Every cold launch: the accent colour grows from the middle as a rounded square (no circles, D-013) until it fills the screen, Div comes up from the bottom edge and says one line, and the speech bubble grows into the app. On first run Div then moves to the avatar on the welcome page and stays there. It takes about three seconds, a tap skips it, and the app loads underneath. With Reduce Motion on, Div and the line show without the movement. This is the one place Div appears outside the avatar and the change mark.

## Open questions

1. Bridge distribution: notarized download, or Mac App Store (sandboxing conflicts with running `claude`, so probably download).
2. What happens when the Mac is off for a week: the phone keeps working; reviews wait. Should the phone show "Div is offline since Tuesday"?
3. LiDAR scan and food depth: build in v1 or after the first TestFlight.
4. Bundle identifiers and the Apple team: `com.azfit.*` is a placeholder.
5. Moving a session: apply or ask (D-012).
6. The per-person calorie floor formula (D-017). (The barcode food database is Open Food Facts, D-035.)
