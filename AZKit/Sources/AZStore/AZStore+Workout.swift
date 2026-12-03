import AZMath
import AZModel
import Foundation
import GRDB

// What the live workout screen needs beyond the plan: the person's strength for starting weights, and the session's
// exercises when one was swapped partway through (D-041).

extension SessionPreview {
    /// The session's exercises for a workout in progress. An exercise swapped out after sets were logged stays in the list
    /// with those sets, finished, and the one that replaced it gets the sets that were left.
    public func lines(with logged: [LoggedSet], library: Library = .standard) -> [Line] {
        var out = lines
        var missing: [String] = []
        for set in logged where !missing.contains(set.exerciseID) && !lines.contains(where: { $0.exerciseID == set.exerciseID }) {
            missing.append(set.exerciseID)
        }
        for exerciseID in missing {
            let sets = logged.filter { $0.exerciseID == exerciseID }
            let reps = sets.map(\.reps)
            var kept = Line(
                id: sets[0].id, exerciseID: exerciseID, name: library.exercise(exerciseID)?.name ?? exerciseID, sets: sets.count,
                repMin: reps.min() ?? 1, repMax: reps.max() ?? 1)
            guard let i = out.firstIndex(where: { $0.swappedFromID == exerciseID }) else {
                out.append(kept)
                continue
            }
            kept.repMin = out[i].repMin
            kept.repMax = out[i].repMax
            let done = logged.count { $0.exerciseID == out[i].exerciseID }
            let left = max(out[i].sets - sets.count, done)
            out[i].sets = left
            if left == 0 { out[i] = kept } else { out.insert(kept, at: i) }
        }
        return out
    }
}

extension AZStore {
    /// What Div's starting weights go on: body weight, sex, and the latest e1RM of every lift in the last half year.
    public func startingWeightPerson(today: String) throws -> StartingWeight.Person {
        let trends = try liftTrends(today: today, days: 180, limit: .max)
        return StartingWeight.Person(
            bodyWeightKg: try latestWeighIn()?.kg, sex: try profile()?.sex,
            lifts: Dictionary(trends.map { ($0.exerciseID, $0.e1rmKg) }, uniquingKeysWith: { first, _ in first }))
    }
}
