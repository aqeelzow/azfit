import AZModel
import Foundation
import GRDB
import Testing

@testable import AZStore

@Suite struct DiscardedSetTests {
    private func setup() throws -> (AZStore, PlannedSession, Workout, LoggedSet, LoggedSet) {
        let store = try AZStore.inMemory()
        var profile = person()
        profile.createdAt = Day.date("2026-11-01") ?? .distantPast
        try store.start(profile, weightKg: 82, today: "2026-11-23")
        let push = try #require(try store.plan().first { $0.session.name == "Push" }?.session)
        let workout = try store.startWorkout(push, today: "2026-11-23")
        let a = LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: 0, loadKg: 80, reps: 8, rir: 2)
        let b = LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: 1, loadKg: 100, reps: 5, rir: 1)
        try store.logSet(a)
        try store.logSet(b)
        try store.finishWorkout(workout.id, pausedSeconds: 120)
        return (store, push, workout, a, b)
    }

    @Test func discardLeavesTheSetOutOfEveryReadAndRestoreBringsItBack() throws {
        let (store, push, workout, _, b) = try setup()
        try store.discardSet(b.id)
        #expect(try store.sets(in: workout.id).count == 1)
        #expect(try store.loggedWorkout(sessionID: push.id, today: "2026-11-25")?.sets.count == 1)
        #expect(try store.records()?.sets.count == 1)
        #expect(try store.liftTrends(today: "2026-11-25").first?.best.loadKg == 80)
        #expect(try store.previousSets(exerciseIDs: ["barbell_bench_press"], before: "2026-11-30")["barbell_bench_press"]?.count == 1)
        // Kept in the table.
        #expect(try store.writer.read { try LoggedSet.fetchCount($0) } == 2)

        try store.restoreSet(b.id)
        #expect(try store.sets(in: workout.id).count == 2)
        #expect(try store.liftTrends(today: "2026-11-25").first?.best.loadKg == 100)
    }

    @Test func discardingIsLoggedForSync() throws {
        let (store, _, _, a, _) = try setup()
        let before =
            try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_log WHERE table_name = 'logged_set'") } ?? 0
        try store.discardSet(a.id)
        try store.restoreSet(a.id)
        let after =
            try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_log WHERE table_name = 'logged_set'") } ?? 0
        #expect(after == before + 2)
        #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_log WHERE deleted = 1") } == 0)
    }

    @Test func aFinishedWorkoutWithNoSetLeftIsNotDone() throws {
        let (store, push, workout, a, b) = try setup()
        #expect(try store.weekSessions(today: "2026-11-23").first { $0.session.id == push.id }?.done == true)
        try store.discardSets(in: workout.id).forEach { _ in }
        #expect(try store.weekSessions(today: "2026-11-23").first { $0.session.id == push.id }?.done == false)
        try store.restoreSets([a.id, b.id])
        #expect(try store.weekSessions(today: "2026-11-23").first { $0.session.id == push.id }?.done == true)

        // Started and finished without logging a set: not done either.
        let other = try store.startWorkout(push, today: "2026-11-24")
        try store.finishWorkout(other.id)
        try store.discardSets(in: workout.id).forEach { _ in }
        #expect(try store.weekSessions(today: "2026-11-24").first { $0.session.id == push.id }?.done == false)
    }

    @Test func aWorkoutWithEverySetDiscardedDisappearsFromTheLog() throws {
        let (store, push, _, a, b) = try setup()
        #expect(try store.loggedWorkouts(sessionID: push.id).count == 1)
        try store.discardSet(a.id)
        try store.discardSet(b.id)
        #expect(try store.loggedWorkouts(sessionID: push.id).isEmpty)
        try store.restoreSet(a.id)
        #expect(try store.loggedWorkouts(sessionID: push.id).count == 1)
    }

    @Test func loggedWorkoutsKeepsEveryWorkoutNewestFirst() throws {
        let (store, push, first, _, _) = try setup()
        let second = try store.startWorkout(push, today: "2026-11-25")
        try store.logSet(LoggedSet(workoutID: second.id, exerciseID: "barbell_bench_press", position: 0, loadKg: 90, reps: 6, rir: 2))
        let all = try store.loggedWorkouts(sessionID: push.id)
        #expect(all.map(\.workout.id) == [second.id, first.id])
        #expect(try store.loggedWorkouts(sessionID: push.id, limit: 1).count == 1)
    }

    @Test func finishingKeepsPausedTime() throws {
        let (store, _, workout, _, _) = try setup()
        let saved = try #require(try store.writer.read { try Workout.fetchOne($0, key: workout.id.uuidString.lowercased()) })
        #expect(saved.pausedSeconds == 120)
    }

    @Test func discardingAnExerciseOrALogIsOneBatchThatUndoesExactlyWhatItChanged() throws {
        let (store, _, workout, a, b) = try setup()
        let squat = LoggedSet(workoutID: workout.id, exerciseID: "back_squat", position: 2, loadKg: 120, reps: 5, rir: 2)
        try store.logSet(squat)
        try store.discardSet(a.id)
        let seq = try store.lastSeq()

        // The exercise: only its live sets, in this workout only.
        let changed = try store.discardSets(in: workout.id, exerciseID: "barbell_bench_press")
        #expect(changed == [b.id])
        #expect(try store.sets(in: workout.id).map(\.id) == [squat.id])
        let logged = try store.changes(after: seq).rows.filter { $0.table == "logged_set" }.map(\.id)
        #expect(logged == [b.id.uuidString.lowercased()])
        try store.restoreSets(changed)
        // The set deleted earlier stays deleted.
        #expect(
            try store.sets(in: workout.id).map(\.id).sorted { $0.uuidString < $1.uuidString }
                == [b.id, squat.id].sorted { $0.uuidString < $1.uuidString })
        #expect(try store.writer.read { try LoggedSet.fetchOne($0, key: a.id.uuidString.lowercased())?.discarded } == true)

        // The log: every live set. Kept in the table.
        let all = try store.discardSets(in: workout.id)
        #expect(Set(all) == [b.id, squat.id])
        #expect(try store.sets(in: workout.id).isEmpty)
        #expect(try store.writer.read { try LoggedSet.fetchCount($0) } == 3)
        #expect(try store.discardSets(in: workout.id).isEmpty)
        try store.restoreSets(all)
        #expect(try store.sets(in: workout.id).count == 2)
    }

    @Test func aLogWithEverySetDeletedNoLongerMarksTheSessionDoneOrReachesDiv() throws {
        let (store, push, workout, _, _) = try setup()
        let day = "2026-11-25"
        #expect(try store.weekSessions(today: day).first { $0.session.id == push.id }?.done == true)
        #expect(try store.week(today: day).contains { $0.state == .done })
        #expect(try store.divData(today: day)?.workouts.count == 1)

        let changed = try store.discardSets(in: workout.id)
        #expect(try store.weekSessions(today: day).first { $0.session.id == push.id }?.done == false)
        #expect(try !store.week(today: day).contains { $0.state == .done })
        #expect(try store.divData(today: day)?.workouts.isEmpty == true)

        try store.restoreSets(changed)
        #expect(try store.weekSessions(today: day).first { $0.session.id == push.id }?.done == true)
        #expect(try store.divData(today: day)?.workouts.count == 1)
    }
}
