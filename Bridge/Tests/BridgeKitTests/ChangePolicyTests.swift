import AZMath
import AZModel
import Foundation
import Testing

@testable import BridgeKit

/// Verdicts for proposals against a weekly snapshot, with the given autonomy.
func verdicts(_ s: WeeklySnapshot, _ autonomy: Autonomy = .standard, _ changes: PlanChange...) -> [Verdict] {
    ChangePolicy.check(changes.map { Proposal($0) }, context: PlanContext(weekly: s, derived: WeeklyMath.derive(s)), autonomy: autonomy)
        .map(\.verdict)
}

@Suite struct CalorieTests {
    @Test func aValidStepAlwaysAsks() throws {
        let s = try snapshot("surplus-too-big")
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2700)) == [.propose])
        #expect(verdicts(s, .askFirst, .setCalorieTarget(newKcal: 2700)) == [.propose])
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2800)) == [.propose])
    }

    @Test func stepsOver200UnderTheFloorOrOffThe50sAreRefused() throws {
        let s = try snapshot("surplus-too-big")
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2600)) == [.refuse])
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2770)) == [.refuse])
        #expect(verdicts(try snapshot("deficit-too-steep"), .standard, .setCalorieTarget(newKcal: 1650)) == [.refuse])
    }

    @Test func refusedWithTooFewCompleteDaysAWaterEventOrTooSoon() throws {
        #expect(verdicts(try snapshot("insufficient-data"), .standard, .setCalorieTarget(newKcal: 1850)) == [.refuse])
        #expect(verdicts(try snapshot("water"), .standard, .setCalorieTarget(newKcal: 2200)) == [.refuse])
        var s = try snapshot("surplus-too-big")
        s.daysSinceLastCalorieChange = 7
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2700)) == [.refuse])
    }

    @Test func cantCutWhileLosingTooFastButCanAddFood() throws {
        let s = try snapshot("deficit-too-steep")
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 1750)) == [.refuse])
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2100)) == [.propose])
    }

    @Test func onlyOneCalorieChangePerReview() throws {
        let s = try snapshot("surplus-too-big")
        #expect(verdicts(s, .standard, .setCalorieTarget(newKcal: 2700), .setCalorieTarget(newKcal: 2750)) == [.propose, .refuse])
    }

    @Test func chatCantMoveCaloriesOrProtein() throws {
        let context = PlanContext(chat: try chatData())
        let checked = ChangePolicy.check(
            [Proposal(.setCalorieTarget(newKcal: 2450)), Proposal(.setProteinTarget(gramsPerKg: 2.1))], context: context,
            autonomy: .standard)
        #expect(checked.map(\.verdict) == [.refuse, .refuse])
    }
}

@Suite struct TrainingChangeTests {
    @Test func proteinRangeDependsOnGoalAndKidneyDiseaseBlocksIt() throws {
        var s = try snapshot("recomp")
        #expect(verdicts(s, .standard, .setProteinTarget(gramsPerKg: 2.0)) == [.propose])
        #expect(verdicts(s, .standard, .setProteinTarget(gramsPerKg: 2.6)) == [.refuse])
        s.user.kidneyDisease = true
        #expect(verdicts(s, .standard, .setProteinTarget(gramsPerKg: 2.0)) == [.refuse])
    }

    @Test func routineLoadIncreaseAppliesBigJumpsAskAndUnknownLiftsAreRefused() throws {
        let s = try snapshot("recomp")
        #expect(verdicts(s, .standard, .setLoad(exercise: "Bench press", newLoadKg: 82.5)) == [.apply])
        #expect(verdicts(s, .askFirst, .setLoad(exercise: "Bench press", newLoadKg: 82.5)) == [.propose])
        #expect(verdicts(s, .standard, .setLoad(exercise: "Back squat", newLoadKg: 115)) == [.propose])
        #expect(verdicts(s, .standard, .setLoad(exercise: "Bench press", newLoadKg: 92.5)) == [.refuse])
        #expect(verdicts(s, .standard, .setLoad(exercise: "Cable fly", newLoadKg: 20)) == [.refuse])
    }

    @Test func volumeIsCappedAndAlwaysAsks() throws {
        var s = try snapshot("recomp")
        #expect(verdicts(s, .standard, .changeVolume(muscle: "Rear delts", deltaSetsPerWeek: 2)) == [.propose])
        #expect(verdicts(s, .standard, .changeVolume(muscle: "Rear delts", deltaSetsPerWeek: 6)) == [.refuse])
        s.volume = [.init(muscle: "Chest", setsThisWeek: 18, mev: 10, mrv: 20)]
        #expect(verdicts(s, .standard, .changeVolume(muscle: "Chest", deltaSetsPerWeek: 4)) == [.refuse])
    }

    @Test func deloadsAlwaysAsk() throws {
        let s = try snapshot("recomp")
        #expect(verdicts(s, .standard, .scheduleDeload(startDate: "2026-11-23", weeks: 1)) == [.propose])
        #expect(verdicts(s, .standard, .scheduleDeload(startDate: "2026-11-23", weeks: 3)) == [.refuse])
        #expect(verdicts(s, .standard, .scheduleDeload(startDate: "next week", weeks: 1)) == [.refuse])
    }

    @Test func swapsAndMovesFollowTheSwitchAndMustNameRealThings() throws {
        let context = PlanContext(chat: try chatData())
        func check(_ change: PlanChange, _ autonomy: Autonomy = .standard) -> Verdict {
            ChangePolicy.check([Proposal(change)], context: context, autonomy: autonomy)[0].verdict
        }
        #expect(check(.swapExercise(from: "Overhead press", to: "Landmine press", weeks: 2)) == .propose)
        #expect(check(.swapExercise(from: "Overhead press", to: "Landmine press", weeks: 2), .allOn) == .apply)
        #expect(check(.swapExercise(from: "Overhead press", to: "Landmine press", weeks: 0), .allOn) == .apply)
        #expect(check(.swapExercise(from: "Overhead press", to: "Landmine press", weeks: 2), .askFirst) == .propose)
        #expect(check(.swapExercise(from: "Overhead press", to: "Landmine press", weeks: 30)) == .refuse)
        #expect(check(.swapExercise(from: "Snatch", to: "Landmine press", weeks: 2)) == .refuse)
        #expect(check(.moveSession(session: "Legs", toDay: "Friday", thisWeekOnly: true)) == .apply)
        #expect(check(.moveSession(session: "Legs", toDay: "Friday", thisWeekOnly: true), .askFirst) == .propose)
        #expect(check(.moveSession(session: "Legs", toDay: "Someday", thisWeekOnly: false)) == .refuse)
        #expect(check(.moveSession(session: "Arms", toDay: "Friday", thisWeekOnly: false)) == .refuse)
    }

    @Test func addAndRemoveFollowTheSwapsSwitchAndReorderApplies() throws {
        let context = PlanContext(chat: try chatData())
        func check(_ change: PlanChange, _ autonomy: Autonomy = .standard) -> Verdict {
            ChangePolicy.check([Proposal(change)], context: context, autonomy: autonomy)[0].verdict
        }
        let add = PlanChange.addExercise(session: "Legs", exercise: "Calf raise", sets: 3, repMin: 10, repMax: 15, position: nil)
        let remove = PlanChange.removeExercise(session: "Legs", exercise: "Calf raise")
        let reorder = PlanChange.reorderExercises(session: "Legs", order: ["A", "B"])
        #expect(check(add, .allOn) == .apply)
        #expect(check(remove, .allOn) == .apply)
        #expect(check(add, .askFirst) == .propose)
        #expect(check(remove, .askFirst) == .propose)
        #expect(check(reorder, .allOn) == .apply)
        #expect(check(reorder, .askFirst) == .apply)
    }

    @Test func sessionExerciseChangesMustBeInRange() throws {
        let context = PlanContext(chat: try chatData())
        func check(_ change: PlanChange) -> Verdict {
            ChangePolicy.check([Proposal(change)], context: context, autonomy: .allOn)[0].verdict
        }
        #expect(check(.addExercise(session: "Legs", exercise: "Calf raise", sets: 11, repMin: 10, repMax: 15, position: nil)) == .refuse)
        #expect(check(.addExercise(session: "Legs", exercise: "Calf raise", sets: 3, repMin: 15, repMax: 10, position: nil)) == .refuse)
        #expect(check(.addExercise(session: "Legs", exercise: "Calf raise", sets: 3, repMin: 10, repMax: 15, position: 0)) == .refuse)
        #expect(check(.addExercise(session: "Arms", exercise: "Calf raise", sets: 3, repMin: 10, repMax: 15, position: nil)) == .refuse)
        #expect(check(.removeExercise(session: "Arms", exercise: "Calf raise")) == .refuse)
        #expect(check(.reorderExercises(session: "Arms", order: ["A", "B"])) == .refuse)
        #expect(check(.reorderExercises(session: "Legs", order: ["A"])) == .refuse)
        #expect(check(.reorderExercises(session: "Legs", order: ["A", "a"])) == .refuse)
    }
}
