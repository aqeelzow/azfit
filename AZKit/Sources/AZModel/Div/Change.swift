/// One change to the plan, as Div returns it in `changes` (D-008). Div has no tools that write: this list is the
/// whole diff, and the bridge checks each one before anything is saved.
public enum PlanChange: Sendable, Equatable {
    case setCalorieTarget(newKcal: Int)
    case setProteinTarget(gramsPerKg: Double)
    case setLoad(exercise: String, newLoadKg: Double)
    /// Sets and rep range for one planned exercise, wherever it appears in the plan. The load stays.
    case setPrescription(exercise: String, sets: Int, repMin: Int, repMax: Int)
    /// An exercise the library doesn't have, so a swap can name it. `muscles` are library muscle IDs that get a full
    /// set; `equipment` is a library equipment ID or "other".
    case addCustomExercise(name: String, muscles: [String], equipment: String)
    /// `weeks` until the original comes back; 0 keeps the swap.
    case swapExercise(from: String, to: String, weeks: Int)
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
        case .addCustomExercise: "add_custom_exercise"
        case .swapExercise: "swap_exercise"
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
        case newKcal, gramsPerKg, exercise, newLoadKg, sets, repMin, repMax, name, muscles, equipment
        case from, to, session, toDay, thisWeekOnly, muscle, deltaSetsPerWeek, startDate, weeks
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
        case "add_custom_exercise":
            change = .addCustomExercise(
                name: try c.decode(String.self, forKey: .name), muscles: try c.decodeIfPresent([String].self, forKey: .muscles) ?? [],
                equipment: try c.decodeIfPresent(String.self, forKey: .equipment) ?? "other")
        case "swap_exercise":
            change = .swapExercise(
                from: try c.decode(String.self, forKey: .from), to: try c.decode(String.self, forKey: .to),
                weeks: try c.decodeIfPresent(Int.self, forKey: .weeks) ?? 0)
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
        case .addCustomExercise(let name, let muscles, let equipment):
            try c.encode(name, forKey: .name)
            try c.encode(muscles, forKey: .muscles)
            try c.encode(equipment, forKey: .equipment)
        case .swapExercise(let from, let to, let weeks):
            try c.encode(from, forKey: .from)
            try c.encode(to, forKey: .to)
            try c.encode(weeks, forKey: .weeks)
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
        case .addCustomExercise(let name, _, _):
            ("Added \(name.lowercasedFirst)", "Not in the library, so it was made for you")
        case .swapExercise(let from, let to, let weeks):
            (
                "Swapped in \(to.lowercasedFirst)",
                weeks == 0 ? "For \(from.lowercasedFirst) · for good" : "For \(from.lowercasedFirst) · \(Self.weeks(weeks))"
            )
        case .moveSession(let session, let day, let thisWeekOnly):
            ("\(session) moved to \(day)", thisWeekOnly ? "This week only" : "From now on")
        case .changeVolume(let muscle, let delta):
            ("\(muscle): \(delta > 0 ? "+" : "")\(delta) sets a week", delta > 0 ? "More volume" : "Less volume")
        case .scheduleDeload(let start, let weeks):
            ("Deload from \(start)", Self.weeks(weeks) + ", lighter loads")
        }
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
