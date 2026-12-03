import AZModel

/// One exercise's sets in a logged workout, ready for the session screen: grouped, shaded by effort, with a best set
/// and the change since last time.
public struct LoggedSetSummary: Sendable, Equatable, Identifiable {
    public var exerciseID: String
    public var sets: [LoggedSet]
    /// The best set by estimated 1RM. The first one wins a tie.
    public var best: LoggedSet
    /// Best estimated 1RM now minus last time's, in kilograms. Nil when the exercise was not done before.
    public var changeKg: Double?

    public var id: String { exerciseID }

    /// Groups sets by exercise in the order each was first logged. Sets keep their order within an exercise.
    public static func group(_ sets: [LoggedSet], previous: [String: [LoggedSet]] = [:]) -> [LoggedSetSummary] {
        var order: [String] = []
        var byExercise: [String: [LoggedSet]] = [:]
        for set in sets where !set.discarded {
            if byExercise[set.exerciseID] == nil { order.append(set.exerciseID) }
            byExercise[set.exerciseID, default: []].append(set)
        }
        return order.compactMap { id in
            guard let own = byExercise[id], let best = bestSet(own) else { return nil }
            let before = previous[id].flatMap(bestSet)
            return LoggedSetSummary(
                exerciseID: id, sets: own, best: best,
                changeKg: before.map { e1rm(best) - e1rm($0) })
        }
    }

    public static func e1rm(_ set: LoggedSet) -> Double {
        Strength.e1rm(loadKg: set.loadKg, reps: set.reps, rir: set.rir)
    }

    public static func bestSet(_ sets: [LoggedSet]) -> LoggedSet? {
        var best: LoggedSet?
        for set in sets where best == nil || e1rm(set) > e1rm(best!) { best = set }
        return best
    }

    /// How hard a set was: 0 (nothing left, the strongest) to 4 (four or more reps left). Nil without RIR.
    public static func effort(rir: Double?) -> Int? {
        guard let rir else { return nil }
        return min(4, max(0, Int(rir.rounded())))
    }

    /// A set's bar length from 0 to 1, against the best set of its exercise, never shorter than `minimum`.
    public func barFraction(_ set: LoggedSet, minimum: Double = 0.18) -> Double {
        let top = Self.e1rm(best)
        guard top > 0 else { return minimum }
        return min(1, max(minimum, Self.e1rm(set) / top))
    }
}
