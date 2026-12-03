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
        #expect(try lines(store).contains { $0.exerciseID == custom.id && $0.name == "Zottman Curl" })
        #expect(try store.volume(today: "2026-11-25").count == Library.standard.muscles.count)
        #expect(try store.withCustomExercises().exercise(custom.id)?.name == "Zottman Curl")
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

    @Test func repsLeftTargetAppliesPersistsShowsAndUndoes() throws {
        let store = try store()
        let seq = try store.lastSeq()
        let saved = try apply(store, .setTargetRIR(exercise: "back squats", rir: 1))
        #expect(saved.map(\.status) == [.applied])
        let rows = try store.plan().flatMap(\.exercises).filter { $0.exerciseID == "back_squat" }
        #expect(!rows.isEmpty && rows.allSatisfy { $0.targetRIR == 1 })
        #expect(try lines(store).first { $0.exerciseID == "back_squat" }?.prescription.hasSuffix("· RIR 1") == true)
        #expect(try lines(store).first { $0.exerciseID == "back_squat" }?.effectiveTargetRIR == 1)
        // The change is in the sync log with its new column.
        let batch = try store.changes(after: seq)
        let sent = batch.rows.filter { $0.table == "planned_exercise" }.compactMap { $0.columns?.first { $0.name == "target_rir" } }
        #expect(!sent.isEmpty && sent.allSatisfy { $0.value == .real(1) })
        try store.undo(saved[0].id)
        let back = try store.plan().flatMap(\.exercises).filter { $0.exerciseID == "back_squat" }
        #expect(back.allSatisfy { $0.targetRIR == nil })
        #expect(try lines(store).first { $0.exerciseID == "back_squat" }?.prescription.contains("RIR") == false)
    }

    @Test func renamingAMealStoresTitleCaseSyncsAndUndoes() throws {
        let store = try store()
        let meal = Meal(
            day: "2026-11-25", name: "Wrap", kcal: 600, kcalLow: 500, kcalHigh: 700, proteinG: 40, carbsG: 50, fatG: 20,
            source: .photo, slot: .lunch)
        try store.logMeal(meal)
        let original = try #require(try store.meals(on: meal.day).first)
        let other = try AZStore.inMemory()
        try other.apply(try store.changes(after: 0), from: "phone")
        let id = meal.id.uuidString.lowercased()
        // Div reads the id.
        #expect(try store.divData(today: "2026-11-25")?.days.first?.meals.first?.id == id)
        let seq = try store.lastSeq()
        let saved = try #require(try apply(store, .renameMeal(mealID: id, name: " chicken shawarma plate ", from: "Stale Title")).first)
        #expect(saved.status == .applied)
        #expect(saved.proposal.change.summary.title == "Renamed Meal: Wrap → Chicken Shawarma Plate")
        var expected = original
        expected.name = "Chicken Shawarma Plate"
        #expect(try store.meals(on: meal.day) == [expected])
        let batch = try store.changes(after: seq)
        try other.apply(batch, from: "phone")
        #expect(try other.meals(on: meal.day) == [expected])

        // Undo on the peer after the person moved and discarded the meal.
        let peerSeq = try other.lastSeq()
        try other.moveMeal(meal.id, to: .dinner)
        try other.removeMeal(meal.id)
        try other.undo(saved.id)
        #expect(try other.meals(on: meal.day).isEmpty)
        try store.apply(try other.changes(after: peerSeq), from: "mac")
        #expect(try store.divChange(saved.id)?.status == .undone)
        #expect(try store.meals(on: meal.day).isEmpty)
        try store.restoreMeal(meal.id)
        expected.name = original.name
        expected.slot = .dinner
        #expect(try store.meals(on: meal.day) == [expected])
    }

    @Test func renamingAnUnknownRemovedOrBadlyNamedMealWaits() throws {
        let store = try store()
        let meal = Meal(day: "2026-11-25", name: "Wrap", kcal: 600, proteinG: 40, carbsG: 50, fatG: 20, source: .typed)
        try store.logMeal(meal)
        let id = meal.id.uuidString
        for change in [
            PlanChange.renameMeal(mealID: UUID().uuidString, name: "Falafel", from: nil), .renameMeal(mealID: id, name: " ", from: nil),
            .renameMeal(mealID: id, name: "  wrap  "), .renameMeal(mealID: id, name: String(repeating: "a", count: 61)),
        ] {
            #expect(try apply(store, change).map(\.status) == [.proposed])
        }
        try store.removeMeal(meal.id)
        #expect(try store.divData(today: meal.day)?.days.flatMap(\.meals).isEmpty == true)
        #expect(try apply(store, .renameMeal(mealID: id, name: "Falafel", from: nil)).map(\.status) == [.proposed])
    }

    @Test func repsLeftTargetOutOfRangeOrNotInThePlanWaits() throws {
        let store = try store()
        for change in [
            PlanChange.setTargetRIR(exercise: "Back squat", rir: 5), .setTargetRIR(exercise: "Back squat", rir: -1),
            .setTargetRIR(exercise: "Snatch", rir: 1),
        ] {
            #expect(try apply(store, change).map(\.status) == [.proposed])
        }
    }

    @Test func repsLeftTargetFeedsTheSessionReviewAndDivsData() throws {
        let store = try store()
        _ = try apply(store, .setTargetRIR(exercise: "Back squat", rir: 0))
        let squat = try #require(try store.plan().flatMap(\.exercises).first { $0.exerciseID == "back_squat" })
        #expect(squat.effectiveTargetRIR == 0)
        #expect(PlannedExercise(sessionID: UUID(), exerciseID: "x", position: 0, sets: 3, repMin: 6, repMax: 8).effectiveTargetRIR == 2)
    }

    @Test func aNewTargetReachesAPeerAndAnUnsetOneIsNotSent() throws {
        let store = try store()
        let other = try AZStore.inMemory()
        _ = try apply(store, .setTargetRIR(exercise: "Back squat", rir: 3))
        try other.apply(try store.changes(after: 0), from: "phone")
        let theirs = try other.plan().flatMap(\.exercises).filter { $0.exerciseID == "back_squat" }
        #expect(!theirs.isEmpty && theirs.allSatisfy { $0.targetRIR == 3 })
        // A plan row nobody set a target on carries no target_rir column, so an older peer still takes it.
        let fresh = try self.store()
        let columns = try fresh.changes(after: 0).rows.filter { $0.table == "planned_exercise" }.compactMap(\.columns)
        #expect(!columns.isEmpty && columns.allSatisfy { !$0.contains { $0.name == "target_rir" } })
    }
}
