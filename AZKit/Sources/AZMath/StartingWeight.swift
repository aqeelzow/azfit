import AZModel
import Foundation

/// The weight already in the field when a set comes up, and Div's starting guess when there is nothing to go on (D-041).
/// A guess is on the light side on purpose: the first set corrects it upwards, which is safer than the other way.
public enum StartingWeight {
    /// What's known about the person.
    public struct Person: Sendable, Equatable {
        public var bodyWeightKg: Double?
        public var sex: Sex?
        /// Latest e1RM per exercise ID, in kg.
        public var lifts: [String: Double]

        public init(bodyWeightKg: Double? = nil, sex: Sex? = nil, lifts: [String: Double] = [:]) {
            self.bodyWeightKg = bodyWeightKg
            self.sex = sex
            self.lifts = lifts
        }
    }

    public enum Source: Sendable, Equatable {
        case coaching
        case planned
        case lastTime
        /// Guessed from another lift, by its name.
        case relatedLift(String)
        case bodyWeight
        /// The exercise is done with body weight alone.
        case noWeightNeeded
        /// Nothing sensible to go on, and why.
        case unknown(String)

        public var isGuess: Bool {
            switch self {
            case .relatedLift, .bodyWeight: true
            case .coaching, .planned, .lastTime, .noWeightNeeded, .unknown: false
            }
        }
    }

    public struct Fill: Sendable, Equatable {
        /// Nil leaves the field empty.
        public var loadKg: Double?
        public var source: Source

        public init(loadKg: Double?, source: Source) {
            self.loadKg = loadKg
            self.source = source
        }
    }

    /// The weight for set `index` (from 0): what coaching said today, the plan, last time's matching set, a guess from
    /// related lifts, then a guess from body weight.
    public static func fill(
        _ exercise: Exercise?, index: Int, repMax: Int, coachedKg: Double?, plannedKg: Double?, previousKg: [Double],
        person: Person, units: UnitSystem, library: Library = .standard
    ) -> Fill {
        if let coachedKg { return Fill(loadKg: coachedKg, source: .coaching) }
        if let plannedKg { return Fill(loadKg: LiftLoads.shown(plannedKg, for: exercise, units: units), source: .planned) }
        if let last = previousKg.indices.contains(index) ? previousKg[index] : previousKg.last {
            return Fill(loadKg: last, source: .lastTime)
        }
        guard let exercise else { return Fill(loadKg: nil, source: .unknown("Not in the library, so this one's yours to pick.")) }
        return guess(exercise, reps: repMax, person: person, units: units, library: library)
    }

    /// Div's starting guess for an exercise never done before.
    public static func guess(
        _ exercise: Exercise, reps: Int, person: Person, units: UnitSystem, library: Library = .standard
    ) -> Fill {
        if LiftLoads.isBodyweight(exercise) { return Fill(loadKg: 0, source: .noWeightNeeded) }
        if LiftLoads.isAssistance(exercise) {
            return Fill(loadKg: nil, source: .unknown("This weight is help, so pick enough to get \(reps)."))
        }
        guard let share = shares[exercise.id] else {
            return Fill(loadKg: nil, source: .unknown("I can't guess this one. Start light."))
        }
        let oneRepMax: Double
        let source: Source
        if let related = related(to: exercise, in: person.lifts, library: library), let theirs = shares[related.exercise.id] {
            oneRepMax = related.e1rm * share / theirs * 0.85
            source = .relatedLift(related.exercise.name)
        } else if let weight = person.bodyWeightKg {
            oneRepMax = min(max(weight, 40), 100) * share * strength(of: exercise, sex: person.sex) * 0.85
            source = .bodyWeight
        } else {
            return Fill(loadKg: nil, source: .unknown("No weigh-in or past lifts to guess from. Start light."))
        }
        // Epley turned around, with 2 reps left like the plan asks.
        let working = oneRepMax / (1 + Double(reps + 2) / 30)
        let step = LiftLoads.step(for: exercise, units: units)
        if let bar = LiftLoads.emptyBar(for: exercise, units: units), working < bar {
            // A little under the bar is fine to start with the bar. Well under it is not.
            guard working >= bar * 0.8 else {
                return Fill(loadKg: nil, source: .unknown("The empty bar may be heavy. Start with a lighter one."))
            }
            return Fill(loadKg: bar, source: source)
        }
        return Fill(loadKg: max(step, LiftLoads.roundedDown(working, step: step)), source: source)
    }

    /// The closest lift in the person's history that this one can be judged from: it trains the same main muscle well, and
    /// both are isolation lifts or neither is.
    static func related(to exercise: Exercise, in lifts: [String: Double], library: Library) -> (exercise: Exercise, e1rm: Double)? {
        func single(_ e: Exercise) -> Bool { e.pattern == "isolation" }
        func overlap(_ other: Exercise) -> Double {
            exercise.muscles.reduce(0) { $0 + min($1.value, other.muscles[$1.key] ?? 0) }
        }
        let main = Set(exercise.primaryMuscles)
        return lifts.compactMap { id, e1rm -> (exercise: Exercise, e1rm: Double)? in
            guard id != exercise.id, e1rm > 0, shares[id] != nil, let other = library.exercise(id), single(other) == single(exercise),
                main.contains(where: { (other.muscles[$0] ?? 0) >= 0.5 })
            else { return nil }
            return (other, e1rm)
        }
        .max { a, b in
            (overlap(a.exercise), a.exercise.equipment == exercise.equipment ? 1 : 0, b.exercise.id)
                < (overlap(b.exercise), b.exercise.equipment == exercise.equipment ? 1 : 0, a.exercise.id)
        }
    }

    /// Women start at about 60% of these upper body numbers and 75% of the lower body ones. Unknown uses the lighter.
    private static func strength(of exercise: Exercise, sex: Sex?) -> Double {
        if sex == .male { return 1 }
        let lower = ["squat", "lunge", "hinge"].contains(exercise.pattern) || !exercise.primaryMuscles.allSatisfy { !legs.contains($0) }
        return lower ? 0.75 : 0.6
    }

    private static let legs: Set<String> = ["quads", "hamstrings", "glutes", "adductors", "abductors", "calves"]

    /// A beginner's one-rep max as a share of body weight, as it's logged (one dumbbell, one side of a cable). Rough
    /// on purpose: they set the proportions between lifts and a light start, and the first set takes it from there.
    static let shares: [String: Double] = [
        "barbell_bench_press": 0.65, "incline_barbell_press": 0.55, "decline_barbell_press": 0.68, "close_grip_bench_press": 0.55,
        "dumbbell_bench_press": 0.24, "incline_dumbbell_press": 0.2, "machine_chest_press": 0.55, "incline_machine_press": 0.45,
        "smith_incline_press": 0.48, "smith_bench_press": 0.58, "incline_dumbbell_fly": 0.08, "cable_fly": 0.1,
        "low_to_high_cable_fly": 0.07, "dumbbell_fly": 0.09, "pec_deck": 0.4, "dumbbell_pullover": 0.2, "overhead_press": 0.42,
        "seated_dumbbell_press": 0.16, "machine_shoulder_press": 0.38, "arnold_press": 0.14, "landmine_press": 0.22,
        "dumbbell_lateral_raise": 0.06, "cable_lateral_raise": 0.05, "machine_lateral_raise": 0.16, "cable_upright_row": 0.25,
        "dumbbell_front_raise": 0.06, "rear_delt_fly": 0.06, "reverse_pec_deck": 0.25, "cable_rear_delt_fly": 0.05, "face_pull": 0.24,
        "deadlift": 1, "lat_pulldown": 0.6, "close_grip_pulldown": 0.6, "single_arm_pulldown": 0.25, "straight_arm_pulldown": 0.25,
        "barbell_row": 0.55, "pendlay_row": 0.5, "dumbbell_row": 0.25, "chest_supported_row": 0.2, "seated_cable_row": 0.58,
        "single_arm_seated_row": 0.25, "wide_grip_cable_row": 0.5, "t_bar_row": 0.4, "machine_row": 0.55, "seal_row": 0.45,
        "rack_pull": 1.1, "barbell_shrug": 0.8, "dumbbell_shrug": 0.3, "good_morning": 0.35, "barbell_curl": 0.3, "ez_bar_curl": 0.3,
        "dumbbell_curl": 0.12, "hammer_curl": 0.13, "incline_hammer_curl": 0.11, "incline_dumbbell_curl": 0.1, "preacher_curl": 0.25,
        "cable_curl": 0.3, "reverse_curl": 0.2, "wrist_curl": 0.1, "bayesian_cable_curl": 0.12, "spider_curl": 0.09,
        "triceps_pushdown": 0.35, "overhead_cable_extension": 0.3, "skull_crusher": 0.25, "overhead_dumbbell_extension": 0.17,
        "dumbbell_kickback": 0.06, "back_squat": 0.85, "front_squat": 0.68, "smith_squat": 0.78, "hack_squat": 0.85,
        "pendulum_squat": 0.65, "belt_squat": 0.85, "leg_press": 1.6, "goblet_squat": 0.3, "bulgarian_split_squat": 0.16,
        "walking_lunge": 0.16, "reverse_lunge": 0.16, "step_up": 0.14, "single_leg_press": 0.7, "leg_extension": 0.55,
        "romanian_deadlift": 0.75, "dumbbell_romanian_deadlift": 0.28, "stiff_leg_deadlift": 0.7, "single_leg_rdl": 0.16,
        "trap_bar_deadlift": 1.05, "sumo_deadlift": 1, "lying_leg_curl": 0.4, "seated_leg_curl": 0.45, "hip_thrust": 0.85,
        "hip_thrust_machine": 0.85, "cable_pull_through": 0.4, "cable_kickback": 0.12, "kettlebell_swing": 0.22, "hip_abduction": 0.5,
        "hip_adduction": 0.5, "standing_calf_raise": 0.8, "seated_calf_raise": 0.5, "leg_press_calf_raise": 1, "cable_crunch": 0.4,
        "ab_crunch_machine": 0.35, "pallof_press": 0.15, "cable_woodchop": 0.15, "farmers_carry": 0.35, "suitcase_carry": 0.25,
    ]
}
