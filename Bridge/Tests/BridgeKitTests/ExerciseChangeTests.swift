import AZModel
import Foundation
import Testing

@testable import BridgeKit

/// Div naming exercises its own way, custom exercises, and changing sets, reps and weight (D-047).
@Suite struct ExerciseChangeTests {
    func check(_ change: PlanChange, _ autonomy: Autonomy = .standard) throws -> Verdict {
        ChangePolicy.check([Proposal(change)], context: PlanContext(chat: try chatData()), autonomy: autonomy)[0].verdict
    }

    @Test func aPlanExerciseIsFoundByAnySpelling() throws {
        #expect(try check(.swapExercise(from: "incline dumbbell press", to: "Landmine press", weeks: 2)) == .propose)
        #expect(try check(.swapExercise(from: "Standing overhead presses", to: "Landmine press", weeks: 2)) == .propose)
        #expect(try check(.setLoad(exercise: "Back squats", newLoadKg: 112.5), .allOn) == .propose)
        #expect(try check(.setLoad(exercise: "Snatch", newLoadKg: 50)) == .refuse)
    }

    @Test func weightChangesAreBoundedAndTheBigOnesAsk() throws {
        // Back squat is 110 kg, one session at the top of its range.
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 110)) == .refuse)
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 105)) == .apply)  // under 10% down
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 105), .askFirst) == .propose)
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 95)) == .propose)  // 14% down
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 125)) == .propose)  // 14% up, asked for in chat
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 200)) == .refuse)
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 0)) == .refuse)
        #expect(try check(.setLoad(exercise: "Back squat", newLoadKg: 100_000)) == .refuse)
        // No working load yet (pull-ups are at 0): the first one asks.
        #expect(try check(.setLoad(exercise: "Pull-up", newLoadKg: 10), .allOn) == .propose)
    }

    @Test func setsAndRepsFollowTheSwitchAndStayInRange() throws {
        // Bench press is 3 x 6-10.
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 4, repMin: 6, repMax: 10)) == .apply)
        #expect(try check(.setPrescription(exercise: "bench presses", sets: 3, repMin: 8, repMax: 12)) == .apply)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 4, repMin: 6, repMax: 10), .askFirst) == .propose)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 5, repMin: 6, repMax: 10)) == .propose)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 3, repMin: 3, repMax: 5)) == .propose)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 3, repMin: 6, repMax: 10)) == .refuse)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 11, repMin: 6, repMax: 10)) == .refuse)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 3, repMin: 10, repMax: 6)) == .refuse)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 3, repMin: 6, repMax: 31)) == .refuse)
        #expect(try check(.setPrescription(exercise: "Bench press", sets: 0, repMin: 6, repMax: 10)) == .refuse)
        #expect(try check(.setPrescription(exercise: "Snatch", sets: 3, repMin: 6, repMax: 10)) == .refuse)
    }

    @Test func repsLeftTargetFollowsTheSwitchAndStaysInRange() throws {
        // Bench press has no target of its own, so it is 2.
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: 1)) == .apply)
        #expect(try check(.setTargetRIR(exercise: "bench presses", rir: 3)) == .apply)
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: 1), .askFirst) == .propose)
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: 0)) == .propose)  // 2 steps
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: 4)) == .propose)
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: 2)) == .refuse)  // no change
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: 5)) == .refuse)
        #expect(try check(.setTargetRIR(exercise: "Bench press", rir: -1)) == .refuse)
        #expect(try check(.setTargetRIR(exercise: "Snatch", rir: 1)) == .refuse)
    }

    @Test func aCustomExerciseIsCheckedBeforeItIsAdded() throws {
        #expect(try check(.addCustomExercise(name: "Zottman curl", muscles: ["biceps", "forearms"], equipment: "dumbbell")) == .apply)
        #expect(try check(.addCustomExercise(name: "Zottman curl", muscles: [], equipment: "other"), .askFirst) == .apply)
        #expect(try check(.addCustomExercise(name: "Zottman curl", muscles: ["wings"], equipment: "dumbbell")) == .refuse)
        #expect(try check(.addCustomExercise(name: "Zottman curl", muscles: ["biceps"], equipment: "jetpack")) == .refuse)
        #expect(try check(.addCustomExercise(name: "", muscles: [], equipment: "other")) == .refuse)
        // The library has it under another spelling: use that.
        #expect(try check(.addCustomExercise(name: "Standing DB Bicep Curl", muscles: ["biceps"], equipment: "dumbbell")) == .refuse)
    }

    @Test func renamingAMealAppliesAloneAndRefusesTheUnusable() throws {
        let meal = try #require(try chatData().days.flatMap(\.meals).first { $0.name == "Chicken shawarma plate" })
        let id = try #require(meal.id)
        let request = Proposal(.renameMeal(mealID: id, name: " falafel plate "), reason: "You identified your lunch as falafel.")
        var context = try PlanContext(chat: chatData())
        let checked = ChangePolicy.check([request], context: context, autonomy: .askFirst)[0]
        #expect(checked.verdict == .apply)
        let twice = ChangePolicy.check([request, request], context: context, autonomy: .allOn)
        #expect(twice.map(\.verdict) == [.apply, .refuse])
        #expect(checked.item.reason == request.reason)
        #expect(checked.item.change.summary.title == "Renamed Meal: Chicken Shawarma Plate → Falafel Plate")
        #expect(try check(.renameMeal(mealID: id, name: String(repeating: "a", count: 60))) == .apply)
        #expect(try check(.renameMeal(mealID: id, name: "A")) == .apply)
        #expect(try check(.renameMeal(mealID: id.uppercased(), name: "  Falafel Plate ", from: nil), .askFirst) == .apply)
        #expect(try check(.renameMeal(mealID: id, name: "Chicken Shawarma Plate", from: nil)) == .refuse)  // no change
        #expect(try check(.renameMeal(mealID: id, name: "   ", from: nil)) == .refuse)
        #expect(try check(.renameMeal(mealID: id, name: String(repeating: "a", count: 61), from: nil)) == .refuse)
        #expect(try check(.renameMeal(mealID: UUID().uuidString, name: "Falafel Plate", from: nil)) == .refuse)
        // The weekly review has no meals to name.
        context.meals = nil
        #expect(ChangePolicy.check([request], context: context, autonomy: .allOn)[0].verdict == .refuse)
    }

    @Test func theNewChangesDecodeFromDivsJSON() throws {
        let text = """
            {"type":"set_prescription","exercise":"Bench press","sets":4,"rep_min":6,"rep_max":8,"reason":"r","evidence":[]}
            """
        let proposal = try DivJSON.decode(Proposal.self, from: Data(text.utf8))
        #expect(proposal.change == .setPrescription(exercise: "Bench press", sets: 4, repMin: 6, repMax: 8))
        let rir = #"{"type":"set_target_rir","exercise":"Bench press","rir":1,"reason":"r","evidence":[]}"#
        let rirProposal = try DivJSON.decode(Proposal.self, from: Data(rir.utf8))
        #expect(rirProposal.change == .setTargetRIR(exercise: "Bench press", rir: 1))
        #expect(rirProposal.change.summary.title == "Bench press: Reps Left Target 1")
        #expect(try DivJSON.decode(Proposal.self, from: DivJSON.encode(rirProposal, pretty: false)) == rirProposal)
        let rename = #"{"type":"rename_meal","meal_id":"abc","name":"falafel plate","reason":"r","evidence":[]}"#
        let renamed = try DivJSON.decode(Proposal.self, from: Data(rename.utf8))
        #expect(renamed.change == .renameMeal(mealID: "abc", name: "falafel plate"))
        #expect(try DivJSON.decode(Proposal.self, from: DivJSON.encode(renamed, pretty: false)) == renamed)
        let custom = """
            {"type":"add_custom_exercise","name":"Zottman curl","muscles":["biceps"],"equipment":"dumbbell","reason":"r","evidence":[]}
            """
        #expect(
            try DivJSON.decode(Proposal.self, from: Data(custom.utf8)).change
                == .addCustomExercise(name: "Zottman curl", muscles: ["biceps"], equipment: "dumbbell"))
        let again = try DivJSON.decode(Proposal.self, from: DivJSON.encode(proposal, pretty: false))
        #expect(again == proposal)
    }

    @Test func searchExercisesAnswersFromTheLibraryAndTheCustomOnes() throws {
        var data = try chatData()
        data.customExercises = [
            CustomExercise(id: "custom_zottman_curl", name: "Zottman curl", primaryMuscles: ["biceps"], equipment: "dumbbell")
        ]
        func search(_ arguments: [String: Any]) throws -> [String: Any] {
            let text = try DivTools(data: data).call("search_exercises", arguments: arguments)
            return try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        }
        let found = try search(["query": "standing DB bicep curl"])
        #expect((found["match"] as? [String: Any])?["name"] as? String == "Dumbbell Curl")
        let custom = try search(["query": "zottman curls"])
        #expect((custom["match"] as? [String: Any])?["custom"] as? Bool == true)
        let none = try search(["query": "wall angel"])
        #expect(none["match"] == nil)
        let results = try search(["query": "", "muscle": "biceps"])["results"] as! [[String: Any]]
        #expect(!results.isEmpty)
    }
}
