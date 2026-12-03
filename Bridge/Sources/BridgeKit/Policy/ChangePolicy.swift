import AZMath
import AZModel

/// What the policy needs to know about the person's plan to check a change. Built from a weekly snapshot or from
/// the data behind chat, so the same rules apply to changes from either.
public struct PlanContext: Sendable {
    public struct Load: Sendable {
        public var loadKg: Double
        public var hitTopOfRangeSessions: Int
        /// The plan's sets and rep range, when the job's data has them.
        public var sets: Int? = nil
        public var repMin: Int? = nil
        public var repMax: Int? = nil
        /// The exercise's reps-left target, when the job's data has it.
        public var targetRIR: Int? = nil
    }

    /// Which job the changes came from. Only the weekly review may move calories or protein.
    public var job: DivJob
    public var goal: Goal
    public var kidneyDisease: Bool
    public var caloriesKcal: Int
    public var calorieFloorKcal: Int
    public var completeDays: Int?
    public var enoughCompleteDays: Bool
    public var calorieChangeAllowedByTime: Bool
    public var daysSinceLastCalorieChange: Int?
    public var losingTooFast: Bool
    public var waterEvents: [String]
    /// Current working loads by exercise name, lowercased.
    public var loads: [String: Load]
    /// Weekly sets and maximum recoverable volume by muscle, lowercased.
    public var volume: [String: (sets: Int, mrv: Int)]
    /// Session names in the plan, lowercased. Nil when the job's data doesn't include the plan.
    public var sessions: Set<String>?
    /// Logged meal names by id (lowercased). Nil when the job's data doesn't include meals.
    public var meals: [String: String]?

    /// The plan's entry for an exercise as Div wrote it: the same name, or the same exercise spelled differently.
    func load(for name: String) -> Load? {
        if let load = loads[name.lowercased()] { return load }
        let names = loads.keys.sorted()
        return ExerciseNames.match(name, among: names).map { loads[names[$0]]! }
    }

    public init(weekly s: WeeklySnapshot, derived d: WeeklyDerived) {
        job = .weeklyReview
        goal = s.user.goal
        kidneyDisease = s.user.kidneyDisease
        caloriesKcal = s.targets.caloriesKcal
        calorieFloorKcal = s.user.calorieFloorKcal
        completeDays = s.intake.completeDays
        enoughCompleteDays = d.enoughCompleteDays
        calorieChangeAllowedByTime = d.calorieChangeAllowedByTime
        daysSinceLastCalorieChange = s.daysSinceLastCalorieChange
        losingTooFast = d.losingTooFast
        waterEvents = s.waterEvents.map(\.type)
        loads = Dictionary(
            s.currentLoads.map { load in
                let range = load.repRange.split(separator: "-").compactMap { Int($0) }
                return (
                    load.exercise.lowercased(),
                    Load(
                        loadKg: load.loadKg, hitTopOfRangeSessions: load.hitTopOfRangeSessions, repMin: range.first, repMax: range.last,
                        targetRIR: Int((load.targetRir ?? 2).rounded()))
                )
            },
            uniquingKeysWith: { first, _ in first })
        volume = Dictionary(
            s.volume.map { ($0.muscle.lowercased(), (sets: $0.setsThisWeek, mrv: $0.mrv)) }, uniquingKeysWith: { first, _ in first })
        sessions = nil
        meals = nil
    }

    public init(chat data: DivData) {
        job = .chat
        goal = data.profile.goal
        kidneyDisease = data.profile.kidneyDisease
        caloriesKcal = data.profile.caloriesKcal
        calorieFloorKcal = data.profile.calorieFloorKcal
        completeDays = nil
        enoughCompleteDays = false
        calorieChangeAllowedByTime = false
        daysSinceLastCalorieChange = nil
        losingTooFast = false
        waterEvents = []
        var loads: [String: Load] = [:]
        for exercise in data.plan.flatMap(\.exercises) where loads[exercise.exercise.lowercased()] == nil {
            loads[exercise.exercise.lowercased()] = Load(
                loadKg: exercise.loadKg, hitTopOfRangeSessions: exercise.hitTopOfRangeSessions ?? 0, sets: exercise.sets,
                repMin: exercise.repMin, repMax: exercise.repMax, targetRIR: Int((exercise.targetRir ?? 2).rounded()))
        }
        self.loads = loads
        volume = [:]
        sessions = Set(data.plan.map { $0.name.lowercased() })
        meals = Dictionary(
            data.days.flatMap(\.meals).compactMap { meal in meal.id.map { ($0.lowercased(), meal.name) } },
            uniquingKeysWith: { first, _ in first })
    }
}

/// Decides each change Div returns: apply, propose (ask first) or refuse (D-009). Hard limits refuse; the
/// person's autonomy switches choose between applying and asking; structural changes always ask.
public enum ChangePolicy {
    public static func check(_ changes: [Proposal], context: PlanContext, autonomy: Autonomy) -> [Checked<Proposal>] {
        var context = context
        var checked = changes.map { proposal in
            let result = check(proposal, context: context, autonomy: autonomy)
            if result.verdict == .apply, case .renameMeal(let mealID, let name, _) = result.item.change {
                context.meals?[mealID] = name
            }
            return result
        }
        // At most one calorie change per review.
        var seenCalorie = false
        for i in checked.indices {
            guard case .setCalorieTarget = checked[i].item.change, checked[i].verdict != .refuse else { continue }
            if seenCalorie {
                checked[i].verdict = .refuse
                checked[i].notes.append("Only one calorie change per review.")
            }
            seenCalorie = true
        }
        return checked
    }

    static func check(_ p: Proposal, context c: PlanContext, autonomy: Autonomy) -> Checked<Proposal> {
        func refuse(_ note: String) -> Checked<Proposal> { Checked(item: p, verdict: .refuse, notes: [note]) }
        func propose(_ notes: String...) -> Checked<Proposal> { Checked(item: p, verdict: .propose, notes: notes) }
        func apply(_ notes: String...) -> Checked<Proposal> { Checked(item: p, verdict: .apply, notes: notes) }

        switch p.change {
        case .setCalorieTarget(let newKcal):
            guard c.job == .weeklyReview else { return refuse("Only the Sunday review changes calories.") }
            let delta = newKcal - c.caloriesKcal
            let size = abs(delta)
            if !c.enoughCompleteDays { return refuse("Only \(c.completeDays ?? 0) complete days; calories need 10 to move.") }
            if !c.calorieChangeAllowedByTime {
                return refuse("The last calorie change was \(c.daysSinceLastCalorieChange ?? 0) days ago; the minimum is 14.")
            }
            if newKcal < c.calorieFloorKcal { return refuse("Below the calorie floor of \(c.calorieFloorKcal).") }
            if size == 0 { return refuse("No change from the current target.") }
            if !Limits.calorieStep.contains(size) {
                return refuse("A step of \(size) kcal is outside \(Limits.calorieStep.lowerBound) to \(Limits.calorieStep.upperBound).")
            }
            if size % Limits.calorieStepMultiple != 0 { return refuse("A step of \(size) kcal isn't a multiple of 50.") }
            if delta < 0 && c.losingTooFast { return refuse("Already losing over 1% a week; calories can't go down.") }
            if !c.waterEvents.isEmpty && !c.losingTooFast {
                return refuse("Water event in the window (\(c.waterEvents.joined(separator: ", "))); the window is extended instead.")
            }
            return propose("Calorie changes always ask first (D-012).")

        case .setProteinTarget(let gramsPerKg):
            guard c.job == .weeklyReview else { return refuse("Only the Sunday review changes protein.") }
            if c.kidneyDisease { return refuse("Protein is set by your doctor.") }
            let range = WeeklyMath.proteinRange(for: c.goal)
            if !range.contains(gramsPerKg) {
                return refuse("\(gramsPerKg) g/kg is outside \(range.lowerBound) to \(range.upperBound) for a \(c.goal.rawValue).")
            }
            return propose()

        case .setLoad(let exercise, let newLoadKg):
            guard let current = c.load(for: exercise) else { return refuse("\"\(exercise)\" isn't in the plan.") }
            if newLoadKg <= 0 || newLoadKg > Limits.loadMaxKg { return refuse("\(newLoadKg) kg isn't a sensible working load.") }
            let delta = newLoadKg - current.loadKg
            if delta == 0 { return refuse("No change from \(current.loadKg) kg.") }
            // No working load yet, so there is no percentage to hold it to: the first one asks.
            if current.loadKg <= 0 { return propose("\(exercise) has no working load yet, so the first one asks first.") }
            let pct = abs(delta) / current.loadKg * 100
            // When the person asks for a bigger move in chat it's theirs to approve; nothing else may go past the limit.
            let limit = delta > 0 ? Limits.loadMaxUpPct : Limits.loadMaxDownPct
            if pct > limit {
                if c.job == .chat && pct <= Limits.loadMaxChatPct {
                    return propose("A change of \(oneDecimal(pct))% is over the \(Int(limit))% step, so it asks first.")
                }
                return refuse("A change of \(oneDecimal(pct))% is over the \(Int(limit))% limit.")
            }
            if delta < 0 {
                if pct > Limits.loadRoutineDownPct { return propose("A large reduction asks first.") }
                return autonomy.workoutTweaks ? apply("Small reduction.") : propose("Load changes ask first in your settings.")
            }
            let routine =
                current.hitTopOfRangeSessions >= Limits.topOfRangeSessionsForRoutine
                && (pct <= Limits.loadRoutinePct || delta <= Limits.loadRoutineKg)
            if !routine { return propose() }
            return autonomy.workoutTweaks ? apply("Routine progression.") : propose("Load changes ask first in your settings.")

        case .setPrescription(let exercise, let sets, let repMin, let repMax):
            guard let current = c.load(for: exercise) else { return refuse("\"\(exercise)\" isn't in the plan.") }
            if !Limits.setsRange.contains(sets) {
                return refuse("\(sets) sets is outside \(Limits.setsRange.lowerBound) to \(Limits.setsRange.upperBound).")
            }
            if !Limits.repsRange.contains(repMin) || !Limits.repsRange.contains(repMax) || repMin > repMax {
                let range = "\(Limits.repsRange.lowerBound) to \(Limits.repsRange.upperBound)"
                return refuse("\(repMin)-\(repMax) reps isn't a rep range from \(range).")
            }
            guard let was = current.sets, let wasMin = current.repMin, let wasMax = current.repMax else {
                return propose("The current sets and reps aren't known here, so it asks first.")
            }
            if (was, wasMin, wasMax) == (sets, repMin, repMax) { return refuse("No change from \(was) x \(wasMin)-\(wasMax).") }
            if abs(sets - was) > Limits.prescriptionMaxSetsStep {
                return refuse("A change of \(abs(sets - was)) sets is over the \(Limits.prescriptionMaxSetsStep) limit.")
            }
            let small = abs(sets - was) <= 1 && abs(repMin - wasMin) <= 2 && abs(repMax - wasMax) <= 2
            if !small { return propose("A bigger change to sets or reps asks first.") }
            return autonomy.workoutTweaks ? apply("Small change.") : propose("Changes to sets and reps ask first in your settings.")

        case .setTargetRIR(let exercise, let rir):
            guard let current = c.load(for: exercise) else { return refuse("\"\(exercise)\" isn't in the plan.") }
            if !Limits.targetRIRRange.contains(rir) {
                return refuse("\(rir) reps left is outside \(Limits.targetRIRRange.lowerBound) to \(Limits.targetRIRRange.upperBound).")
            }
            guard let was = current.targetRIR else { return propose("The current target isn't known here, so it asks first.") }
            if was == rir { return refuse("No change from \(was) reps left.") }
            if abs(rir - was) > Limits.targetRIRRoutineStep { return propose("A bigger change to the target asks first.") }
            return autonomy.workoutTweaks ? apply("Small change.") : propose("Changes to reps left ask first in your settings.")

        case .renameMeal(let mealID, let name, _):
            guard let newName = PlanChange.mealName(name) else {
                return refuse("A meal name is \(Limits.mealNameLength.lowerBound) to \(Limits.mealNameLength.upperBound) characters.")
            }
            guard let meals = c.meals else { return refuse("This job can't see the meal log.") }
            guard let was = meals[mealID.lowercased()] else { return refuse("No meal with id \"\(mealID)\" in the log.") }
            if PlanChange.mealName(was) == newName { return refuse("The meal is already called \"\(was)\".") }
            var checked = apply("Only the name changes, and Undo puts it back.")
            checked.item.change = .renameMeal(mealID: mealID.lowercased(), name: newName, from: was)
            return checked

        case .addCustomExercise(let name, let muscles, let equipment):
            if let problem = CustomExercise.problem(name: name, muscles: muscles, equipment: equipment) { return refuse(problem) }
            if let known = Library.standard.exercise(named: name) {
                return refuse("\"\(name)\" is \(known.name) in the library: use that name.")
            }
            return apply("Only adds the name to the library; the plan changes with the swap.")

        case .swapExercise(let from, let to, let weeks):
            if from.lowercased() == to.lowercased() { return refuse("Swapping \"\(from)\" for itself.") }
            if c.load(for: from) == nil { return refuse("\"\(from)\" isn't in the plan.") }
            if !Limits.swapWeeks.contains(weeks) {
                return refuse("A swap of \(weeks) weeks is outside 0 to \(Limits.swapWeeks.upperBound).")
            }
            return autonomy.swaps ? apply() : propose("Swaps ask first in your settings.")

        case .addExercise(let session, let exercise, let sets, let repMin, let repMax, let position):
            if !Limits.setsRange.contains(sets) {
                return refuse("\(sets) sets is outside \(Limits.setsRange.lowerBound) to \(Limits.setsRange.upperBound).")
            }
            if !Limits.repsRange.contains(repMin) || !Limits.repsRange.contains(repMax) || repMin > repMax {
                let range = "\(Limits.repsRange.lowerBound) to \(Limits.repsRange.upperBound)"
                return refuse("\(repMin)-\(repMax) reps isn't a rep range from \(range).")
            }
            if let position, position < 1 { return refuse("Position \(position) isn't a place in the session.") }
            if let sessions = c.sessions, !sessions.contains(session.lowercased()) { return refuse("\"\(session)\" isn't in the plan.") }
            if exercise.trimmingCharacters(in: .whitespaces).isEmpty { return refuse("No exercise named.") }
            return autonomy.swaps ? apply() : propose("Adding and removing exercises asks first in your settings.")

        case .removeExercise(let session, let exercise):
            if let sessions = c.sessions, !sessions.contains(session.lowercased()) { return refuse("\"\(session)\" isn't in the plan.") }
            if exercise.trimmingCharacters(in: .whitespaces).isEmpty { return refuse("No exercise named.") }
            return autonomy.swaps ? apply() : propose("Adding and removing exercises asks first in your settings.")

        case .reorderExercises(let session, let order):
            if let sessions = c.sessions, !sessions.contains(session.lowercased()) { return refuse("\"\(session)\" isn't in the plan.") }
            if order.count < 2 { return refuse("A new order needs at least two exercises.") }
            if Set(order.map { $0.lowercased() }).count != order.count { return refuse("The new order names an exercise twice.") }
            return apply("Only the order changes, and Undo puts it back.")

        case .moveSession(let session, let toDay, _):
            guard Limits.weekdays.contains(where: { $0.lowercased() == toDay.lowercased() }) else {
                return refuse("\"\(toDay)\" isn't a day of the week.")
            }
            guard let sessions = c.sessions else { return propose() }
            if !sessions.contains(session.lowercased()) { return refuse("\"\(session)\" isn't in the plan.") }
            return autonomy.moves ? apply() : propose("Moves ask first in your settings.")

        case .changeVolume(let muscle, let delta):
            if delta == 0 || abs(delta) > Limits.volumeMaxDelta {
                return refuse("A change of \(delta) sets is outside 1 to \(Limits.volumeMaxDelta) either way.")
            }
            if let v = c.volume[muscle.lowercased()], v.sets + delta > v.mrv {
                return refuse("That would put \(muscle) above the \(v.mrv) sets a week it can recover from.")
            }
            return propose()

        case .scheduleDeload(let startDate, let weeks):
            if !Limits.deloadWeeks.contains(weeks) { return refuse("A deload of \(weeks) weeks is out of range.") }
            if !isDate(startDate) { return refuse("\"\(startDate)\" isn't a date.") }
            return propose()
        }
    }
}

func oneDecimal(_ value: Double) -> String { String(format: "%.1f", value) }

/// YYYY-MM-DD.
func isDate(_ s: String) -> Bool {
    s.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil
}
