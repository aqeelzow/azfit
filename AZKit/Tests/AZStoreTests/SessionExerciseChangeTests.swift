import AZModel
import Foundation
import Testing

@testable import AZStore

/// Div adding, removing and reordering a session's exercises.
@Suite struct SessionExerciseChangeTests {
    func store() throws -> AZStore {
        let store = try AZStore.inMemory()
        try store.start(person(), weightKg: 82, today: "2026-11-23")
        return store
    }

    func apply(_ store: AZStore, _ changes: PlanChange...) throws -> [DivChange] {
        try store.record(changes.map { Checked(item: Proposal($0, reason: "Because."), verdict: .apply) }, job: "chat", today: "2026-11-25")
    }

    /// The first session's name and its exercises in order.
    func first(_ store: AZStore) throws -> (name: String, rows: [PlannedExercise]) {
        let plan = try #require(try store.plan().first)
        return (plan.session.name, plan.exercises.filter { $0.sessionID == plan.session.id }.sorted { $0.position < $1.position })
    }

    func name(_ id: String) -> String { Library.standard.exercise(id)?.name ?? id }

    /// A library exercise the session doesn't have.
    func outsider(_ rows: [PlannedExercise]) -> String {
        let have = Set(rows.map(\.exerciseID))
        return Library.standard.exercises.first { !have.contains($0.id) }!.id
    }

    @Test func addPutsItAtThePositionShiftsTheRestAndUndoTakesItOut() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let new = outsider(rows)
        let saved = try apply(
            store, .addExercise(session: session.uppercased(), exercise: name(new), sets: 3, repMin: 8, repMax: 12, position: 2))
        #expect(saved.map(\.status) == [.applied])
        let now = try first(store).rows
        #expect(now.map(\.position) == Array(0..<(rows.count + 1)))
        #expect(now[1].exerciseID == new)
        #expect(now[1].sets == 3 && now[1].repMin == 8 && now[1].repMax == 12)
        #expect(now.filter { $0.exerciseID != new }.map(\.exerciseID) == rows.map(\.exerciseID))
        try store.undo(saved[0].id)
        #expect(try first(store).rows == rows)
    }

    @Test func addWithoutAPositionGoesLastAndAPositionTooBigIsClamped() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let ids = Library.standard.exercises.map(\.id).filter { id in !rows.contains { $0.exerciseID == id } }
        _ = try apply(store, .addExercise(session: session, exercise: name(ids[0]), sets: 3, repMin: 8, repMax: 12, position: nil))
        _ = try apply(store, .addExercise(session: session, exercise: name(ids[1]), sets: 3, repMin: 8, repMax: 12, position: 99))
        #expect(try first(store).rows.map(\.exerciseID) == rows.map(\.exerciseID) + [ids[0], ids[1]])
    }

    @Test func removeTakesItOutClosesTheGapAndUndoBringsItBack() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let saved = try apply(store, .removeExercise(session: session, exercise: name(rows[0].exerciseID)))
        #expect(saved.map(\.status) == [.applied])
        let now = try first(store).rows
        #expect(now.map(\.exerciseID) == rows.dropFirst().map(\.exerciseID))
        #expect(now.map(\.position) == Array(0..<(rows.count - 1)))
        try store.undo(saved[0].id)
        #expect(try first(store).rows == rows)
    }

    @Test func removeKeepsLoggedHistoryByNotTouchingIt() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let before = try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM logged_set") }
        _ = try apply(store, .removeExercise(session: session, exercise: name(rows[1].exerciseID)))
        #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM logged_set") } == before)
    }

    @Test func reorderRewritesPositionsAndUndoRestoresThem() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let saved = try apply(store, .reorderExercises(session: session, order: rows.reversed().map { name($0.exerciseID) }))
        #expect(saved.map(\.status) == [.applied])
        #expect(try first(store).rows.map(\.exerciseID) == rows.reversed().map(\.exerciseID))
        #expect(try first(store).rows.map(\.position) == Array(0..<rows.count))
        try store.undo(saved[0].id)
        #expect(try first(store).rows == rows)
    }

    @Test func changesThatCantBeCarriedOutAskInsteadAndChangeNothing() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let known = name(rows[0].exerciseID)
        let outside = name(outsider(rows))
        let refused: [PlanChange] = [
            .addExercise(session: "Nope", exercise: outside, sets: 3, repMin: 8, repMax: 12, position: nil),
            .addExercise(session: session, exercise: known, sets: 3, repMin: 8, repMax: 12, position: nil),
            .addExercise(session: session, exercise: "Not a real lift 123", sets: 3, repMin: 8, repMax: 12, position: nil),
            .addExercise(session: session, exercise: outside, sets: 0, repMin: 8, repMax: 12, position: nil),
            .addExercise(session: session, exercise: outside, sets: 3, repMin: 12, repMax: 8, position: nil),
            .removeExercise(session: "Nope", exercise: known),
            .removeExercise(session: session, exercise: outside),
            .reorderExercises(session: "Nope", order: rows.map { name($0.exerciseID) }),
            .reorderExercises(session: session, order: rows.dropFirst().map { name($0.exerciseID) }),
            .reorderExercises(session: session, order: rows.dropFirst().map { name($0.exerciseID) } + [outside]),
        ]
        for change in refused {
            let saved = try apply(store, change)
            #expect(saved.map(\.status) == [.proposed], "\(change)")
            #expect(saved[0].undo == nil)
        }
        #expect(try first(store).rows == rows)
    }

    @Test func theLastExerciseOfASessionStays() throws {
        let store = try store()
        let (session, rows) = try first(store)
        for row in rows.dropLast() { _ = try apply(store, .removeExercise(session: session, exercise: name(row.exerciseID))) }
        let saved = try apply(store, .removeExercise(session: session, exercise: name(rows.last!.exerciseID)))
        #expect(saved.map(\.status) == [.proposed])
        #expect(try first(store).rows.count == 1)
    }

    @Test func removeFindsAnExerciseByTheNameItWasSwappedFrom() throws {
        let store = try store()
        let (session, rows) = try first(store)
        let new = outsider(rows)
        _ = try apply(store, .swapExercise(from: name(rows[0].exerciseID), to: name(new), weeks: 0))
        _ = try apply(store, .removeExercise(session: session, exercise: name(rows[0].exerciseID)))
        #expect(try first(store).rows.map(\.exerciseID) == rows.dropFirst().map(\.exerciseID))
    }
}
