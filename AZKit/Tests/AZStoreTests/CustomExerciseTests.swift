import AZModel
import Foundation
import Testing

@testable import AZStore

/// Div naming an exercise the library spells differently or doesn't have (D-047), and changing sets and reps.
@Suite struct CustomExerciseTests {
    func store() throws -> AZStore {
        let store = try AZStore.inMemory()
        try store.start(person(), weightKg: 82, today: "2026-11-23")
        return store
    }

    func apply(_ store: AZStore, _ changes: PlanChange...) throws -> [DivChange] {
        try store.record(changes.map { Checked(item: Proposal($0, reason: "Because."), verdict: .apply) }, job: "chat", today: "2026-11-25")
    }

    func lines(_ store: AZStore) throws -> [SessionPreview.Line] {
        try store.weekSessions(today: "2026-11-25").flatMap(\.lines)
    }

    @Test func aCloseSpellingSwapsInTheLibraryExercise() throws {
        let store = try store()
        let saved = try apply(
            store, .swapExercise(from: "Seated DB shoulder press", to: "Standing DB lateral raises", weeks: 2))
        #expect(saved.map(\.status) == [.applied])
        #expect(try store.plan().flatMap(\.exercises).map(\.exerciseID).contains("dumbbell_lateral_raise"))
        #expect(try store.customExercises().isEmpty)
    }

    @Test func aCustomExerciseIsAddedThenSwappedInWithItsOwnName() throws {
        let store = try store()
        let saved = try apply(
            store, .addCustomExercise(name: "Zottman curl", muscles: ["biceps", "forearms"], equipment: "dumbbell"),
            .swapExercise(from: "Seated dumbbell shoulder press", to: "zottman curls", weeks: 0))
        #expect(saved.map(\.status) == [.applied, .applied])
        let custom = try #require(try store.customExercises().first)
        #expect(custom.id == "custom_zottman_curl")
        #expect(custom.primaryMuscles == ["biceps", "forearms"])
        #expect(try store.plan().flatMap(\.exercises).filter { $0.exerciseID == custom.id }.count == 2)
        // Screens name it, and it counts toward volume.
        #expect(try lines(store).contains { $0.exerciseID == custom.id && $0.name == "Zottman curl" })
        #expect(try store.volume(today: "2026-11-25").count == Library.standard.muscles.count)
        #expect(try store.withCustomExercises().exercise(custom.id)?.name == "Zottman curl")
        #expect(try store.divSwap(into: custom.id)?.id == saved[1].id)
        // The swap undoes; the library entry stays so nothing that refers to it loses its name.
        try store.undo(saved[1].id)
        #expect(try store.plan().flatMap(\.exercises).filter { $0.exerciseID == custom.id }.isEmpty)
        #expect(try store.customExercises().count == 1)
        // What Div reads names it, and the search tool's data carries it.
        let data = try #require(try store.divData(today: "2026-11-25"))
        #expect(data.customExercises?.map(\.name) == ["Zottman curl"])
    }

    @Test func addingSomethingTheLibraryHasChangesNothing() throws {
        let store = try store()
        _ = try apply(store, .addCustomExercise(name: "DB curls", muscles: ["biceps"], equipment: "dumbbell"))
        #expect(try store.customExercises().isEmpty)
    }

    @Test func aBadCustomExerciseWaitsForThePersonInsteadOfBreakingThePlan() throws {
        let store = try store()
        let saved = try apply(store, .addCustomExercise(name: "Zottman curl", muscles: ["bicepz"], equipment: "dumbbell"))
        #expect(saved.map(\.status) == [.proposed])
        #expect(try store.customExercises().isEmpty)
    }

    @Test func customExercisesSyncLikeThePlan() throws {
        let phone = try store()
        let mac = try AZStore.inMemory()
        _ = try apply(phone, .addCustomExercise(name: "Zottman curl", muscles: ["biceps"], equipment: "dumbbell"))
        let batch = try phone.changes(after: 0)
        #expect(batch.rows.contains { $0.table == "custom_exercise" && $0.id == "custom_zottman_curl" })
        try mac.apply(batch, from: "phone")
        #expect(try mac.customExercises().map(\.name) == ["Zottman curl"])
        #expect(try phone.snapshot().rows.contains { $0.table == "custom_exercise" })
    }

    @Test func setsAndRepsChangeForEveryUseAndUndo() throws {
        let store = try store()
        let was = try #require(try store.plan().flatMap(\.exercises).first { $0.exerciseID == "back_squat" })
        let saved = try apply(store, .setPrescription(exercise: "back squats", sets: 4, repMin: 5, repMax: 8))
        #expect(saved.map(\.status) == [.applied])
        let rows = try store.plan().flatMap(\.exercises).filter { $0.exerciseID == "back_squat" }
        #expect(!rows.isEmpty && rows.allSatisfy { ($0.sets, $0.repMin, $0.repMax) == (4, 5, 8) })
        #expect(rows.allSatisfy { $0.loadKg == was.loadKg })
        #expect(try lines(store).first { $0.exerciseID == "back_squat" }?.prescription.hasPrefix("4 × 5") == true)
        try store.undo(saved[0].id)
        let back = try #require(try store.plan().flatMap(\.exercises).first { $0.exerciseID == "back_squat" })
        #expect((back.sets, back.repMin, back.repMax) == (was.sets, was.repMin, was.repMax))
    }

    @Test func aPrescriptionOutsideTheLimitsOrNotInThePlanWaits() throws {
        let store = try store()
        for change in [
            PlanChange.setPrescription(exercise: "Back squat", sets: 11, repMin: 5, repMax: 8),
            .setPrescription(exercise: "Back squat", sets: 3, repMin: 9, repMax: 8),
            .setPrescription(exercise: "Back squat", sets: 3, repMin: 0, repMax: 8),
            .setPrescription(exercise: "Snatch", sets: 3, repMin: 5, repMax: 8),
        ] {
            #expect(try apply(store, change).map(\.status) == [.proposed])
        }
    }

    @Test func aLoadChangeFindsTheExerciseByAnySpelling() throws {
        let store = try store()
        let saved = try apply(store, .setLoad(exercise: "back squats", newLoadKg: 100))
        #expect(saved.map(\.status) == [.applied])
        #expect(try store.plan().flatMap(\.exercises).filter { $0.exerciseID == "back_squat" }.allSatisfy { $0.loadKg == 100 })
    }
}
