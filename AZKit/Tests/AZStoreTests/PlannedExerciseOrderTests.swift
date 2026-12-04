import AZModel
import Foundation
import Testing

@testable import AZStore

@Suite struct PlannedExerciseOrderTests {
    @Test func reorderPersistsContiguousPositionsAndSyncsOnlyChangedRows() throws {
        let store = try AZStore.inMemory()
        try store.start(person(), weightKg: nil, today: "2026-11-25")
        let plan = try store.plan()
        let session = try #require(plan.first)
        let original = session.exercises.map(\.id)
        var order = original
        order.swapAt(0, 1)
        let before = try store.lastSeq()

        try store.reorderPlannedExercises(sessionID: session.session.id, orderedIDs: order)

        let updated = try store.plan()
        let reordered = try #require(updated.first).exercises
        #expect(reordered.map(\.id) == order)
        #expect(reordered.map(\.position) == Array(order.indices))
        #expect(updated.dropFirst().flatMap(\.exercises) == plan.dropFirst().flatMap(\.exercises))
        let changes = try store.changes(after: before)
        #expect(changes.lastSeq == before + 2)
        #expect(changes.rows.allSatisfy { $0.table == "planned_exercise" })
        #expect(Set(changes.rows.map(\.id)) == Set(order.prefix(2).map { $0.uuidString.lowercased() }))

        try store.reorderPlannedExercises(sessionID: session.session.id, orderedIDs: order)
        #expect(try store.lastSeq() == changes.lastSeq)
    }

    @Test func reorderRefusesMissingDuplicateAndForeignIDs() throws {
        let store = try AZStore.inMemory()
        try store.start(person(), weightKg: nil, today: "2026-11-25")
        let plan = try store.plan()
        let session = try #require(plan.first)
        let original = session.exercises.map(\.id)
        let first = try #require(original.first)
        let foreign = try #require(plan.dropFirst().first?.exercises.first?.id)
        let before = try store.lastSeq()

        for invalid in [Array(original.dropFirst()), [first] + original.dropLast(), [foreign] + original.dropFirst()] {
            #expect(throws: AZStore.PlannedExerciseOrderError.mismatchedIDs) {
                try store.reorderPlannedExercises(sessionID: session.session.id, orderedIDs: invalid)
            }
        }

        #expect(try store.plan().flatMap(\.exercises) == plan.flatMap(\.exercises))
        #expect(try store.lastSeq() == before)
    }
}
