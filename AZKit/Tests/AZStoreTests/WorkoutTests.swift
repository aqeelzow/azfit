import AZMath
import AZModel
import Foundation
import Testing

@testable import AZStore

private let monday = "2026-11-23"

@Suite struct WorkoutTests {
    private func push() throws -> (store: AZStore, session: SessionPreview, workout: Workout) {
        let store = try AZStore.inMemory()
        try store.start(person(), weightKg: 82, today: monday)
        let session = try #require(try store.weekSessions(today: monday).first { $0.session.name == "Push" })
        return (store, session, try store.startWorkout(session.session, today: monday))
    }

    private func log(_ store: AZStore, _ workout: Workout, _ id: String, count: Int, kg: Double = 60, reps: Int = 8) throws {
        let start = try store.sets(in: workout.id).count
        for i in 0..<count {
            try store.logSet(LoggedSet(workoutID: workout.id, exerciseID: id, position: start + i, loadKg: kg, reps: reps, rir: 2))
        }
    }

    private func lines(_ store: AZStore, _ workout: Workout) throws -> [SessionPreview.Line] {
        let session = try #require(try store.weekSessions(today: monday).first { $0.session.name == "Push" })
        return session.lines(with: try store.sets(in: workout.id))
    }

    @Test func aSwapMidExerciseKeepsTheLoggedSets() throws {
        let (store, session, workout) = try push()
        let first = session.lines[0]
        try log(store, workout, first.exerciseID, count: 2)
        try store.swapExercise(first.exerciseID, to: "machine_chest_press")
        let after = try lines(store, workout)
        #expect(after.count == session.lines.count + 1)
        #expect(after[0].exerciseID == first.exerciseID && after[0].sets == 2)
        #expect(after[1].exerciseID == "machine_chest_press" && after[1].sets == first.sets - 2 && after[1].id == first.id)
        #expect(try store.sets(in: workout.id).count == 2)
        // Swapping back puts it the way it was, sets included.
        try store.swapExercise("machine_chest_press", to: first.exerciseID)
        #expect(try lines(store, workout).map(\.exerciseID) == session.lines.map(\.exerciseID))
    }

    @Test func aSwapAfterEverySetAddsNothingToday() throws {
        let (store, session, workout) = try push()
        try log(store, workout, session.lines[0].exerciseID, count: session.lines[0].sets)
        try store.swapExercise(session.lines[0].exerciseID, to: "machine_chest_press")
        let after = try lines(store, workout)
        #expect(after.count == session.lines.count && after[0].exerciseID == session.lines[0].exerciseID)
    }

    @Test func removingAnExerciseDropsItFromThatSessionAndQueuesIt() throws {
        let (store, session, workout) = try push()
        let first = session.lines[0]
        try log(store, workout, first.exerciseID, count: 1)
        let before = try store.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_log WHERE deleted = 1") }
        try store.removePlannedExercise(sessionID: session.session.id, exerciseID: first.exerciseID)
        let after = try #require(try store.weekSessions(today: monday).first { $0.session.id == session.session.id })
        #expect(after.lines.map(\.exerciseID) == session.lines.dropFirst().map(\.exerciseID))
        let positions = try store.all(PlannedExercise.self).filter { $0.sessionID == session.session.id }.map(\.position).sorted()
        #expect(positions == Array(0..<positions.count))
        #expect(try store.sets(in: workout.id).count == 1)
        let queued = try store.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_log WHERE deleted = 1") }
        #expect(queued == (before ?? 0) + 1)
    }

    @Test func swapBeforeAnySetJustShowsTheNewExercise() throws {
        let (store, session, workout) = try push()
        try store.swapExercise(session.lines[0].exerciseID, to: "machine_chest_press")
        let after = try lines(store, workout)
        #expect(after[0].exerciseID == "machine_chest_press" && after[0].sets == session.lines[0].sets)
    }

    @Test func startingWeightsReadBodyWeightAndLifts() throws {
        let (store, _, workout) = try push()
        try log(store, workout, "barbell_bench_press", count: 1, kg: 100)
        let person = try store.startingWeightPerson(today: monday)
        #expect(person.bodyWeightKg == 82)
        #expect((person.lifts["barbell_bench_press"] ?? 0) > 130)
    }

    /// 50 kg shows as 110 lb, a little under 50 kg. Lifting it is lifting the plan.
    @Test func liftingThePlanAsShownInPoundsCountsAsThePlan() throws {
        let (store, session, workout) = try push()
        let id = session.lines[0].exerciseID
        var profile = try #require(try store.profile())
        profile.units = .canadian
        try store.save(profile)
        for (planned, rows) in try store.plan() where planned.id == session.session.id {
            for var row in rows where row.exerciseID == id {
                row.loadKg = 50
                try store.save(row)
            }
        }
        try log(store, workout, id, count: session.lines[0].sets, kg: UnitSystem.canadian.loadKg(110), reps: session.lines[0].repMax)
        let report = try #require(try store.sessionReport(workout.id))
        #expect(Strength.derive(report).exercises[0].allSetsAtTopOfRange)
    }
}
