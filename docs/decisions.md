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

### D-040 The person picks Div's account: ChatGPT or Claude
**Accepted** (Aqeel, 2026-12-02). Extends D-007.
- The bridge's menu lists ChatGPT and Claude with a check mark on the one in use. The choice is saved on the Mac (`DivAccounts`, UserDefaults `divAccount`). The default, and the answer to a saved value this version doesn't know, is ChatGPT.
- Switching changes which command line runs the next job: `codex exec` (GPT-6.2 Astra) or `claude -p` (the models in D-018). A job already running finishes where it started. Nobody is signed out, and AZfit stores no login.
- There is no fallback. If the chosen account isn't installed or signed in, the menu and the phone say so, and Div waits.
- Sign in, "Sign in again or change account" and Install belong to the chosen account and open that tool's own sign-in in Terminal. It's the same login the person uses with that tool elsewhere on the Mac.
- The status message has an optional `account`. Older phones ignore it, and a phone that gets none, or one it doesn't know, uses wording that names no account. The wire version stays 1.
- Div's system prompt names both accounts, so one prompt serves both. `div` takes `--account chatgpt|claude` (default `chatgpt`) and doesn't read the app's choice.

### D-041 Div coaches during the workout, on the phone
**Accepted** (Aqeel, 2026-12-02). Extends D-030 and D-038.
- **The weight is filled in** (`StartingWeight`): today's coaching for the exercise, the plan's load, last time's matching set, a guess from a related lift, then a guess from body weight and sex. Bodyweight exercises fill 0. Guesses are deterministic (D-010), err light, land on weights that exist (5 lb, 2.5 kg, 2 kg dumbbells, never under the empty bar), are labelled as Div's starting guess and are never saved to the plan. With nothing sensible to go on the field stays empty and says why. Upcoming sets show their weight too. Planned kg shows as a loadable weight in pounds, and lifting that counts as lifting the plan.
- **Coaching after each set is local** (`SetCoach`): the rules of `Div/prompts/jobs/in-workout.md` in Swift, instant and with the Mac off. Above the range, or at the top with 2 or more reps over the target left: go up one step. Under the range, or 2 or more under the target RIR: 5 to 10% lighter. In range but fading: same weight, fewer reps. On target: stay. Two sets in a row 3 or more under the range: stop. No RIR means reps only (D-036).
- Where it goes further than the prompt: reaching the top of the range to failure takes reps off, not weight; stopping short with plenty left isn't too heavy; a step over 20% of the load changes reps first; a guess that was 4 or more reps too light moves up to 10%.
- It's for the rest of today only, and always the person's to change. The last set of an exercise says what it likely means for next time. The session review still owns the plan. Going up fills the weight field without asking, which `InWorkoutPolicy` would propose: it's a field the person sees before lifting. With "Reps, weight and rest" off, Div asks before any weight change.
- **Effort the person didn't give isn't read.** The picker starts on 2 for every set and that is still what's saved, but coaching and Ask Div read a set's RIR only when they picked it, or answered about it.
- **Questions** are local, at most one at a time, each kind once per exercise, only when the answer changes the next set: "Did that feel easy?", "Ready to go up to 105?", "Any pain, or just tired?", and "Drop to 95?" with the switch off. The last button is always Chat. "Yes" to easy saves 4 or more left on that set. Pain stops the exercise. Not answering changes nothing, and logging the next set moves on.
- **Ask Div** is chat with an optional `workout` (`WorkoutContext`): only what's on screen and logged, with weights as text in the person's unit. Older phones and bridges still work, and the wire version stays 1. If the Mac can't be reached, the question stays in the field.
- A swap mid-exercise keeps the logged sets under the old exercise, and the new one gets the sets that were left.

### D-044 Logging out backs up first, and clears only what the Mac holds
**Accepted** (2026-12-02). Custom foods now sync incrementally, like the other tables, to a Mac whose status says it can take them (`BridgeStatus.customFoods`). Foods already on a phone are queued once by the v9 migration, which is forward-only, so databases that already ran v8 get them too. A Mac that can't take them is owed them: the phone keeps them pending and sends them when the Mac can, even though its sequence moved past them. Logging out is two steps. `prepareLogOut` drains sync, backs up the full snapshot, and needs the persisted acknowledgement to reach the newest local sequence. `finishLogOut(losingUnsaved:)` clears in one transaction that rechecks the newest sequence and the unsent count, so a write after the backup, or an unsent change the person didn't choose to discard, stops the wipe. The Mac refuses a backup that would overwrite a row changed there since the phone's last sync, and writes nothing. Body scans are set aside by one rename and restored if the wipe fails. The pairing is forgotten last. Nothing is logged for sync when clearing, so the Mac never sees a deletion.

### D-045 The phone races every way to the Mac and keeps the link a moment after leaving
**Accepted** (2026-12-02). Connecting no longer waits for Bonjour. The addresses in the pairing code are tried at once, while Bonjour searches, and a Bonjour hit is tried the moment it appears. The first to finish the hello wins and the others are cancelled and closed (`Race.firstSuccess`, one claim so two late finishers can't both take the link). Each attempt gives up after 5 seconds. A good network connects in about a second. Retries after a drop wait 0.5, 1, 2, 5, then 10 seconds, reset by a success, and the phone retries at once when the network comes back. Leaving the app keeps the connection for about 30 seconds (the same background task that lets Div finish an answer), so a quick switch back finds it up. The last working address is not remembered; Bonjour covers a changed port.

### D-046 The person can stop Div mid-answer
**Accepted** (2026-12-02). While Div answers in chat, the send arrow becomes a Stop button. Stopping keeps the person's message, shows a quiet "Stopped" on Div's side and lets them send again at once. Cancelling the task that asked (`BridgeConnection.ask`) ends the wait with `CancellationError`, stops resending, and sends a new wire message `cancel` with the request ID. An older Bridge skips the unknown message (`Channel` ignores what it can't decode) and finishes the job, so the phone just stops waiting; the wire version stays 1. On the Mac the job's task is cancelled: the CLI process gets SIGTERM, and SIGKILL 2 seconds later if it's still there. Nothing is saved (no changes, no memories) and the request ID is remembered as stopped, so a late or repeated ask with it gets "Stopped", never a cached answer. A cancel that arrives before its request is honoured too. The phone keeps no stopped marker beyond the open conversation; the Mac never held the chat itself.

### D-047 Div names exercises loosely, can add ones the library lacks, and can change sets, reps and weight
**Accepted** (2026-12-02). Extends D-008 and D-009.
- **Why it failed.** Names were matched by exact lowercase text, so "Standing DB bicep curl" was a different exercise from "Dumbbell curl": a swap or load change naming it was refused ("isn't in the plan") or, past the policy, became a proposal that could never be approved ("isn't in the exercise library yet"). A load change on an unmatched name silently did nothing. Div also had no change type for sets or reps, and a load change on an exercise with no working load yet was always refused (100% over the 10% limit).
- **Matching** (`ExerciseNames` in AZModel, pure): case, punctuation, hyphens and plurals don't matter; DB, BB, KB, EZ, SA, OH, OHP, RDL and "single" for "one" are spelled out. A name matches the same name first. Failing that, filler words (standing, seated, bicep, tricep, free, a, the, with, using) are dropped from the query, and it matches when that fits exactly one library name; then the query is tried against library names with their fillers left out. Modifiers that change the lift (incline, decline, preacher, lying, reverse, single-arm) are never fillers, and two possible matches means no match. The policy and the store use the same matcher against the plan and the library.
- **Custom exercises.** `custom_exercise` (id `custom_<slug>`, name, main muscles, equipment) is a synced table (migration v10). `Library.adding(_:)` puts them next to the shipped exercises, and the store reads them wherever it names an exercise, so screens, the session review and Div's data show the proper name and credit volume. Div adds one with `add_custom_exercise` (name, library muscle ids, equipment or "other") ahead of the swap that names it, after calling the new read tool `search_exercises` and finding no match. The policy refuses unknown muscles or equipment and a name the library already has; a valid one applies alone, since it changes nothing in the plan. It has no Undo: the swap does. A peer on an older build can't take the new table, so the phone and the Mac should be updated together.
- **Sets, reps and weight.** `set_prescription` (exercise, sets, rep_min, rep_max) changes every use of the exercise and keeps its load. Sets 1 to 10, reps 1 to 30, min at most max, no change refused, sets move at most 3 per change. One set and a rep or two either way is small: it applies when "Reps, weight and rest" is on, otherwise asks. Anything bigger asks. `set_load` keeps its 10% up and 20% down limits, but in chat a bigger move up to 50% asks instead of being refused, an exercise with no working load yet asks, and a reduction up to 10% applies when the switch is on. Weights are kg on the wire; the card text and the app show the person's unit.

### D-048 The food scan reads depth from a Core ML model on every phone and fuses it over the plate
**Accepted** (2026-12-02). Replaces the camera-only stereo matcher, which could not handle smooth, textureless food (median error 20%, the true volume inside its range 44% of the time on simulated plates).
- **Flow.** Tap the plate's centre and rim, then pan slowly around the plate for about 5 seconds. A frame is kept about every 5 degrees of bearing (8 to 14 frames, up to a 65 degree arc). Each frame goes through the depth model while the person is still panning. Nothing leaves the phone.
- **Model.** Depth Anything V2 Small, Apple's Core ML conversion (`apple/coreml-depth-anything-v2-small`, F16, 49 MB, Apache-2.0, in `App/Models/DepthAnythingV2/`, committed). Input 518 by 392, output a relative disparity image (larger is closer, known only up to an affine change of inverse depth). Loaded by URL, so the generated Swift class is off (`COREML_CODEGEN_LANGUAGE: None`). If it can't load, a phone without LiDAR is sent to Photo Mode. LiDAR phones skip the model and use `sceneDepth`, which is already metric.
- **Fusion** (`FoodDepthFusion` in AZMath, pure). Each frame is aligned to metric by a robust (RANSAC then Tukey) fit of inverse depth on disparity over the table around the plate, whose depth the ARKit pose gives exactly. A second pass refits with the bare plate floor beside the food as extra known depth and a slow warp across the image, and drops a frame it can't confirm. Pixels are back-projected into a 64 by 64 height map over the plate (about 4 mm cells) and the frames agree per cell by the densest cluster of heights, so a patch the model got wrong (glossy food) never wins. The floor is the lowest cluster of heights inside 70% of the radius, rising with the rim beyond it. Volume is the height above the floor over food cells, inside 95% of the radius. The range is the estimate plus or minus its spread when three frames are left out (jackknife), added in quadrature to 18% for the model (6% for LiDAR), plus the share of cells no frame saw. Fewer than 6 frames (3 with LiDAR), too little movement around the plate (under 15 cm), a table that can't be fitted, a floor that isn't flat, over 20% of the plate unseen, or a range wider than 80% of the estimate means no result, and the person gets Photo Mode.
- **Accuracy so far is simulated only.** On rendered plates with simulated model output (a random affine change per frame, a slow warp, noise, glossy patches of nonsense, ARKit-like pose drift), 20 unseen scenes: median error 7.5%, 90th percentile 17%, true volume inside the range 90%, all accepted (the 12 scenes tuned on: 4.4%, 18%, 92%). Real food is the open test: real model errors are not this kind of error, glossy and dark food is where Depth Anything is weakest, and bowls are out of scope.
- Div and the wire types are unchanged: a scan still produces a `MealVolume` range and a food area.

### D-049 Div can change the reps-left target per exercise
**Accepted** (2026-12-03). Extends D-008, D-009 and D-047.
- **Why.** The target RIR was a constant (2) in the set coach, the session review and Div's context, so Div could not push a lift closer to failure late in a block or back off when recovery was poor.
- **Stored.** `planned_exercise.target_rir` (REAL, nil is the default 2; migration v11). Whole numbers 0 to 4, matching the Reps Left picker. The sync triggers fire on any column, so it syncs like the rest of the row. A row with no target is sent without the column, so a build from before it keeps syncing until a target is set; a row that arrives without it clears the target (which is how Undo puts it back). A peer on an older build can't take a set target, so update the phone and the Mac together.
- **Used.** The set coach's situation, Div's workout context (`target_rir`), the session review's prescription, and the plan and weekly data Div reads (`target_rir`). The prescription text shows " · RIR 1" only when the target isn't 2.
- **Change.** `set_target_rir` (exercise, rir 0 to 4, reason) changes every use of the exercise. Out of range, not in the plan or no change is refused. A step of 1 applies when "Reps, weight and rest" is on, otherwise asks; a bigger step asks. The Div log shows it as "Lat Pulldown: Reps Left Target 1". Chat and the weekly review may use it.

### D-050 Div can rename a logged meal in chat
**Accepted** (2026-12-03). Chat looks up the meal in `get_food_log` and uses its UUID in a `rename_meal` change with a new name and a one-sentence reason. When several meals fit, Div asks which one the person meant.
- ChangePolicy applies a rename on its own. It refuses unknown or discarded meals, names outside 1 to 60 characters after trimming, and names that already display the same way in Title Case.
- AZStore updates the existing meal name with `FoodName.title`. Chat and the Div Log show the previous and new titles. Undo restores the previous name and marks the change undone, preserving subsequent edits to portions, timing and discard status. The meal and change use ordinary sync.

### D-051 Water can be edited to a total, with a 10 L ceiling
**Accepted** (2026-12-03). Extends the water counting in D-035.
- **Editing.** The Eat screen's water sheet sets the day's total or adds and subtracts amounts, on any day shown. A change is saved as the difference, a new `water_log` row, so earlier entries and sync stay intact. A total never goes below 0 and never above 10 L, whichever way it is reached (`WaterEdit` in AZMath).
- **Typing.** An explicit "ml" or "L" always wins. A bare number of 20 or less is litres ("1.5" is 1500 ml); a larger bare number is millilitres ("250"). Text that isn't a number, or is over 10 L, is not accepted and can't be saved.
- **Take back.** The minus button removes the latest addition (marked removed, never deleted); if a subtraction was already logged, the rest of that addition stays so the total doesn't jump.

### D-052 A food can be logged without a time
**Accepted** (2026-12-03). Extends D-051's Eat screen and the sync rules of D-049.
- **Stored.** `meal.has_time` (INTEGER, default 1; migration v13). `at` stays for ordering, the slot and sync, and is a stand-in when there is no time. A food from an older peer decodes as having a time. Like the reps-left target (D-049), a food with a time is sent without the column and a row that arrives without it has a time, so a peer on an older build keeps syncing until a food without a time exists; after that, update the phone and the Mac together.
- **Setting.** "Log Food Times" under Food in What Div knows (the Div screen, also reached by Settings on the calorie target), on by default, phone only. It applies at one point, `AppEnvironment.logMeal`, which every way of logging a new food goes through (search, barcode, typed, photo, voice, quick add, Log Again). The edit sheet has its own "Log Time" switch per food.
- **Shown.** A row without a time shows only its estimate text, with no separator. Div's `get_food_log` leaves `time` out for it, so Div never reads a made-up time.
- **Deleting logs.** A log, an exercise or a set in Train's logged section is deleted as `discarded` (never a row delete) in one transaction, and Undo restores exactly the sets that call changed. A finished workout whose sets were all deleted no longer marks its session done, and Div's data leaves it out. Deleting a whole log never runs on a full swipe.

### D-053 Div can add, remove and reorder a session's exercises in chat
**Accepted** (2026-12-03). Until now chat could only swap one exercise for another.
- **Changes.** `add_exercise` (session, exercise, sets, rep range, optional 1-based position), `remove_exercise` (session, exercise) and `reorder_exercises` (session, every exercise in the new order). Chat only; the weekly review keeps its list.
- **Policy.** Add and remove follow the swaps setting: they apply when it is on, otherwise ask. Reorder applies. Sets 1 to 10 and reps 1 to 30 as for `set_prescription`. A session name that isn't in the plan is refused.
- **Store.** Positions stay 0-based and contiguous. An add needs a library exercise (so `add_custom_exercise` goes first) and is refused if the session already has it. A remove also matches an exercise that was swapped out, and is refused for a session's last exercise. A reorder must name exactly the session's exercises. Several sessions with the same name are all changed. Undo restores the changed rows and deletes an added one. Logged sets point at library exercise IDs, not plan rows, so history is untouched.

### D-054 A supplement checklist on Eat, and brands on food rows
**Accepted** (2026-12-03). Extends D-049's sync rules and D-051's Eat screen.
- **Model.** `Supplement` (name, amount, unit, weekdays 1 = Monday to 7 = Sunday, removed, optional "Counts As" micronutrient) and `SupplementLog` (supplement, day, taken). Migration v15, tables `supplement` and `supplement_log` (one log per supplement per day), both synced with the usual triggers. A peer on an older build refuses the new tables, so update the phone and the Mac together.
- **Never delete.** Removing a supplement sets `removed`: later days stop listing it, days where it was ticked still do. Unticking sets `taken` to false and keeps the row.
- **Eat.** A Supplements card after water lists the day's due supplements with a square check (works on past days). "Manage" opens a list, a search over a built-in catalog (names and aliases) and a form with name, amount, unit, Counts As and days.
- **Micronutrients.** A taken supplement with a Counts As nutrient adds to that day's totals (`SupplementMath` converts g, mg, µg and vitamin D IU, where 40 IU is 1 µg). Vitamin A in IU, and capsules, tablets, scoops and ml, count nothing, and the form says so. The Micronutrients note reads "From 2 of 3 foods and 1 supplement".
- **Brand.** `meal.brand` (migration v16, null when unset and left out of sync when null). Set from the food's brand when a database, barcode or custom food is logged; photo, quick-add and described meals have none. The row's second line is the time, then the brand ("2:35 PM · Brand"); with no time the brand leads. Older foods are not backfilled.

### D-055 Each macro has its own color, and amounts leave food names

- **Colors.** Protein is blue (`AZColor.protein`), carbs teal (`AZColor.carbs`), fat pink (`AZColor.fat`). Protein no longer borrows the accent purple, so the three never look alike. A micronutrient limit's bar keeps the old lavender as `AZColor.limit`. No yellow (D-013).
- **Amounts.** A logged food's stored name keeps its amount ("Basmati Rice, 175 g"), but rows show the name alone and put the amount after the time ("21:20 · 175 g · Tesco"). A bare count reads as servings ("1 serving"). Edit Food shows "Amount (g)" for gram amounts and scales by it.
- **Edit Food** can add or change a logged food's micronutrients. Typed values replace the label's; clearing them all leaves the food with none.
- **Meal breakdown.** Tapping a meal's heading on Eat opens its calories, macros against the day's targets, micronutrients and foods.

### D-056 Micronutrient sources sheet and caffeine

- **Note.** The Micronutrients note reads "6/7 foods · 1/2 supplements": foods with micronutrients over foods logged, supplements that count over supplements taken. A part with nothing is left out. Tapping it opens a sheet of what isn't counting and why (`MealMath.coverage`): foods with no micronutrients ("Quick add", "Photo estimate", "No label data"; tapping one opens Edit Food) and taken supplements that can't count (no Counts As, capsules, tablets, scoops or ml, vitamin A in IU), plus a line on what does.
- **Caffeine** is a micronutrient (mg, a limit, daily value 400). Open Food Facts reports grams, so it is stored as grams times 1000. The Caffeine and Coffee (95 mg) catalog entries count as caffeine. It joins the short Eat list on days with any caffeine.
- **Half-life.** Each intake decays by `0.5^(hours / 5)` (`CaffeineMath`). Timed foods use their log time; a taken supplement uses when it was ticked (`supplement_log.at`, no migration). Foods without a time are left out and the line says so. Eat shows "About 120 mg in you now · under 50 mg by 22:40" on today only, refreshed each minute. 50 mg is the sleep-friendly line.

### D-057 Caffeine chart

- Tapping the caffeine row opens a sheet with the day's total against 400 mg, the current amount, a Swift Charts curve sampled every 10 minutes from the earlier of the first intake and 6:00 to midnight, the 50 mg line, a "now" rule on today, a tick at each intake and the intake list (untimed foods listed apart, not in the chart). Yesterday's intakes decay into the day. Colour is `AZColor.caffeine`.

### D-058 Supplement reminders

**Accepted** (2026-12-05).
- **Storage.** `supplement.remind_minute` (migration v17), minutes after midnight, null for no reminder. Null is left out when sending and filled on receive, so a peer on an older build keeps working until a reminder is set. The Mac Bridge shares AZKit, so it needs a rebuild to accept the column.
- **Notifications.** Local, one repeating calendar notification per supplement per weekday, identifier `supplement.<id>.<weekday>` (the app's Monday = 1). `SupplementReminders` maps weekdays to `Calendar`'s Sunday = 1. The app diffs against pending requests after any change, at launch and after a sync pulls rows. Permission is asked when a reminder is first turned on; if denied the form says so and links to Settings.
- **Not done.** A supplement already ticked today is still notified (repeating triggers can't know), and there is no "Mark Taken" action (the app has no notification delegate).

## Open questions

1. Bridge distribution: notarized download, or Mac App Store (sandboxing conflicts with running `claude`, so probably download).
2. What happens when the Mac is off for a week: the phone keeps working; reviews wait. Should the phone show "Div is offline since Tuesday"?
3. LiDAR scan and food depth: build in v1 or after the first TestFlight.
4. Bundle identifiers and the Apple team: `com.azfit.*` is a placeholder.
5. Moving a session: apply or ask (D-012).
6. The per-person calorie floor formula (D-017). (The barcode food database is Open Food Facts, D-035.)
