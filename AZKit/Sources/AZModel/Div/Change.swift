/// One change to the plan, as Div returns it in `changes` (D-008). Div has no tools that write: this list is the
/// whole diff, and the bridge checks each one before anything is saved.
public enum PlanChange: Sendable, Equatable {
    case setCalorieTarget(newKcal: Int)
    case setProteinTarget(gramsPerKg: Double)
    case setLoad(exercise: String, newLoadKg: Double)
    /// Sets and rep range for one planned exercise, wherever it appears in the plan. The load stays.
    case setPrescription(exercise: String, sets: Int, repMin: Int, repMax: Int)
    /// Reps to leave in the tank on one planned exercise, wherever it appears in the plan: 0 to 4.
    case setTargetRIR(exercise: String, rir: Int)
    /// A logged meal from the food log. The bridge fills in its previous name for the change card.
    case renameMeal(mealID: String, name: String, from: String? = nil)
    /// An exercise the library doesn't have, so a swap can name it. `muscles` are library muscle IDs that get a full
    /// set; `equipment` is a library equipment ID or "other".
    case addCustomExercise(name: String, muscles: [String], equipment: String)
    /// `weeks` until the original comes back; 0 keeps the swap.
    case swapExercise(from: String, to: String, weeks: Int)
    /// Adds an exercise to a planned session. `position` is 1-based; nil puts it at the end.
    case addExercise(session: String, exercise: String, sets: Int, repMin: Int, repMax: Int, position: Int?)
    /// Takes an exercise out of a planned session. Logged sets stay.
    case removeExercise(session: String, exercise: String)
    /// Puts a session's exercises in a new order. `order` names every exercise in the session.
    case reorderExercises(session: String, order: [String])
    /// `thisWeekOnly` moves one session; otherwise the plan changes.
    case moveSession(session: String, toDay: String, thisWeekOnly: Bool)
    case changeVolume(muscle: String, deltaSetsPerWeek: Int)
    case scheduleDeload(startDate: String, weeks: Int)

    /// The `type` string in the JSON, e.g. "set_calorie_target".
    public var kind: String {
        switch self {
        case .setCalorieTarget: "set_calorie_target"
        case .setProteinTarget: "set_protein_target"
        case .setLoad: "set_load"
        case .setPrescription: "set_prescription"
        case .setTargetRIR: "set_target_rir"
        case .renameMeal: "rename_meal"
        case .addCustomExercise: "add_custom_exercise"
        case .swapExercise: "swap_exercise"
        case .addExercise: "add_exercise"
        case .removeExercise: "remove_exercise"
        case .reorderExercises: "reorder_exercises"
        case .moveSession: "move_session"
        case .changeVolume: "change_volume"
        case .scheduleDeload: "schedule_deload"
        }
    }
}

/// A change with the sentence the person reads and the numbers it rests on.
public struct Proposal: Codable, Sendable, Equatable {
    public var change: PlanChange
    public var reason: String
    public var evidence: [String]

    public init(_ change: PlanChange, reason: String = "", evidence: [String] = []) {
        self.change = change
        self.reason = reason
        self.evidence = evidence
    }

    // Flat on the wire: { "type": "set_load", "exercise": ..., "new_load_kg": ..., "reason": ..., "evidence": [...] }.
    // Case names are camelCase because DivJSON converts keys from snake_case before matching them.
    private enum CodingKeys: String, CodingKey {
        case type, reason, evidence
        case newKcal, gramsPerKg, exercise, newLoadKg, sets, repMin, repMax, rir, name, muscles, equipment, mealId
        case from, to, session, toDay, thisWeekOnly, muscle, deltaSetsPerWeek, startDate, weeks, position, order
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reason = try c.decode(String.self, forKey: .reason)
        evidence = try c.decodeIfPresent([String].self, forKey: .evidence) ?? []
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "set_calorie_target":
            change = .setCalorieTarget(newKcal: try c.decode(Int.self, forKey: .newKcal))
        case "set_protein_target":
            change = .setProteinTarget(gramsPerKg: try c.decode(Double.self, forKey: .gramsPerKg))
        case "set_load":
            change = .setLoad(
                exercise: try c.decode(String.self, forKey: .exercise), newLoadKg: try c.decode(Double.self, forKey: .newLoadKg))
        case "set_prescription":
            change = .setPrescription(
                exercise: try c.decode(String.self, forKey: .exercise), sets: try c.decode(Int.self, forKey: .sets),
                repMin: try c.decode(Int.self, forKey: .repMin), repMax: try c.decode(Int.self, forKey: .repMax))
        case "set_target_rir":
            change = .setTargetRIR(exercise: try c.decode(String.self, forKey: .exercise), rir: try c.decode(Int.self, forKey: .rir))
        case "rename_meal":
            change = .renameMeal(
                mealID: try c.decode(String.self, forKey: .mealId), name: try c.decode(String.self, forKey: .name),
                from: try c.decodeIfPresent(String.self, forKey: .from))
        case "add_custom_exercise":
            change = .addCustomExercise(
                name: try c.decode(String.self, forKey: .name), muscles: try c.decodeIfPresent([String].self, forKey: .muscles) ?? [],
                equipment: try c.decodeIfPresent(String.self, forKey: .equipment) ?? "other")
        case "swap_exercise":
            change = .swapExercise(
                from: try c.decode(String.self, forKey: .from), to: try c.decode(String.self, forKey: .to),
                weeks: try c.decodeIfPresent(Int.self, forKey: .weeks) ?? 0)
        case "add_exercise":
            change = .addExercise(
                session: try c.decode(String.self, forKey: .session), exercise: try c.decode(String.self, forKey: .exercise),
                sets: try c.decode(Int.self, forKey: .sets), repMin: try c.decode(Int.self, forKey: .repMin),
                repMax: try c.decode(Int.self, forKey: .repMax), position: try c.decodeIfPresent(Int.self, forKey: .position))
        case "remove_exercise":
            change = .removeExercise(
                session: try c.decode(String.self, forKey: .session), exercise: try c.decode(String.self, forKey: .exercise))
        case "reorder_exercises":
            change = .reorderExercises(
                session: try c.decode(String.self, forKey: .session), order: try c.decode([String].self, forKey: .order))
        case "move_session":
            change = .moveSession(
                session: try c.decode(String.self, forKey: .session), toDay: try c.decode(String.self, forKey: .toDay),
                thisWeekOnly: try c.decodeIfPresent(Bool.self, forKey: .thisWeekOnly) ?? false)
        case "change_volume":
            change = .changeVolume(
                muscle: try c.decode(String.self, forKey: .muscle), deltaSetsPerWeek: try c.decode(Int.self, forKey: .deltaSetsPerWeek))
        case "schedule_deload":
            change = .scheduleDeload(
                startDate: try c.decode(String.self, forKey: .startDate), weeks: try c.decode(Int.self, forKey: .weeks))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown change type \"\(type)\"")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(change.kind, forKey: .type)
        switch change {
        case .setCalorieTarget(let newKcal):
            try c.encode(newKcal, forKey: .newKcal)
        case .setProteinTarget(let gramsPerKg):
            try c.encode(gramsPerKg, forKey: .gramsPerKg)
        case .setLoad(let exercise, let newLoadKg):
            try c.encode(exercise, forKey: .exercise)
            try c.encode(newLoadKg, forKey: .newLoadKg)
        case .setPrescription(let exercise, let sets, let repMin, let repMax):
            try c.encode(exercise, forKey: .exercise)
            try c.encode(sets, forKey: .sets)
            try c.encode(repMin, forKey: .repMin)
            try c.encode(repMax, forKey: .repMax)
        case .setTargetRIR(let exercise, let rir):
            try c.encode(exercise, forKey: .exercise)
            try c.encode(rir, forKey: .rir)
        case .renameMeal(let mealID, let name, let from):
            try c.encode(mealID, forKey: .mealId)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(from, forKey: .from)
        case .addCustomExercise(let name, let muscles, let equipment):
            try c.encode(name, forKey: .name)
            try c.encode(muscles, forKey: .muscles)
            try c.encode(equipment, forKey: .equipment)
        case .swapExercise(let from, let to, let weeks):
            try c.encode(from, forKey: .from)
            try c.encode(to, forKey: .to)
            try c.encode(weeks, forKey: .weeks)
        case .addExercise(let session, let exercise, let sets, let repMin, let repMax, let position):
            try c.encode(session, forKey: .session)
            try c.encode(exercise, forKey: .exercise)
            try c.encode(sets, forKey: .sets)
            try c.encode(repMin, forKey: .repMin)
            try c.encode(repMax, forKey: .repMax)
            try c.encodeIfPresent(position, forKey: .position)
        case .removeExercise(let session, let exercise):
            try c.encode(session, forKey: .session)
            try c.encode(exercise, forKey: .exercise)
        case .reorderExercises(let session, let order):
            try c.encode(session, forKey: .session)
            try c.encode(order, forKey: .order)
        case .moveSession(let session, let toDay, let thisWeekOnly):
            try c.encode(session, forKey: .session)
            try c.encode(toDay, forKey: .toDay)
            try c.encode(thisWeekOnly, forKey: .thisWeekOnly)
        case .changeVolume(let muscle, let deltaSetsPerWeek):
            try c.encode(muscle, forKey: .muscle)
            try c.encode(deltaSetsPerWeek, forKey: .deltaSetsPerWeek)
        case .scheduleDeload(let startDate, let weeks):
            try c.encode(startDate, forKey: .startDate)
            try c.encode(weeks, forKey: .weeks)
        }
        try c.encode(reason, forKey: .reason)
        try c.encode(evidence, forKey: .evidence)
    }
}

extension PlanChange {
    /// What the change card says: a short title ("Swapped in landmine press") and a detail line
    /// ("For overhead press · 2 weeks"). Plain text, no markdown.
    public var summary: (title: String, detail: String) {
        switch self {
        case .setCalorieTarget(let kcal):
            ("Calories to \(kcal.formatted()) kcal", "Daily target")
        case .setProteinTarget(let grams):
            ("Protein to \(Self.number(grams)) g per kg", "Daily target")
        case .setLoad(let exercise, let kg):
            ("\(exercise) to \(Self.number(kg)) kg", "Next session")
        case .setPrescription(let exercise, let sets, let repMin, let repMax):
            ("\(exercise) to \(sets) x \(repMin == repMax ? "\(repMin)" : "\(repMin)-\(repMax)")", "Sets and reps, next session")
        case .setTargetRIR(let exercise, let rir):
            ("\(exercise): Reps Left Target \(rir)", "Next session")
        case .renameMeal(_, let name, let from):
            Self.renamed(name: name, from: from)
        case .addCustomExercise(let name, _, _):
            ("Added \(name.lowercasedFirst)", "Not in the library, so it was made for you")
        case .swapExercise(let from, let to, let weeks):
            (
                "Swapped in \(to.lowercasedFirst)",
                weeks == 0 ? "For \(from.lowercasedFirst) · for good" : "For \(from.lowercasedFirst) · \(Self.weeks(weeks))"
            )
        case .addExercise(let session, let exercise, let sets, let repMin, let repMax, _):
            ("Added \(exercise.lowercasedFirst)", "To \(session) · \(sets) x \(repMin == repMax ? "\(repMin)" : "\(repMin)-\(repMax)")")
        case .removeExercise(let session, let exercise):
            ("Removed \(exercise.lowercasedFirst)", "From \(session)")
        case .reorderExercises(let session, _):
            ("\(session) Exercises Reordered", "New order")
        case .moveSession(let session, let day, let thisWeekOnly):
            ("\(session) moved to \(day)", thisWeekOnly ? "This week only" : "From now on")
        case .changeVolume(let muscle, let delta):
            ("\(muscle): \(delta > 0 ? "+" : "")\(delta) sets a week", delta > 0 ? "More volume" : "Less volume")
        case .scheduleDeload(let start, let weeks):
            ("Deload from \(start)", Self.weeks(weeks) + ", lighter loads")
        }
    }

    public static let mealNameLength = 1...60

    /// A meal's new name as it is stored: trimmed, 1 to 60 characters, in Title Case. Nil when it isn't a usable name.
    public static func mealName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mealNameLength.contains(trimmed.count) else { return nil }
        let title = FoodName.title(trimmed)
        return mealNameLength.contains(title.count) ? title : nil
    }

    private static func renamed(name: String, from: String?) -> (title: String, detail: String) {
        let new = FoodName.title(name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let from, !from.isEmpty else { return ("Renamed Meal to \(new)", "Name Only") }
        return ("Renamed Meal: \(FoodName.title(from)) → \(new)", "Name Only")
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private static func weeks(_ count: Int) -> String {
        count == 1 ? "1 week" : "\(count) weeks"
    }
}

extension String {
    /// "Overhead press" to "overhead press" for the middle of a sentence. Leaves acronyms ("RDL") alone.
    var lowercasedFirst: String {
        guard let first, first.isUppercase, !(dropFirst().first?.isUppercase ?? false) else { return self }
        return first.lowercased() + dropFirst()
    }
}
