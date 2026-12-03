import Foundation
import Testing

@testable import AZModel

@Suite struct ExerciseNamesTests {
    let library = Library.standard

    func id(_ name: String) -> String? { library.exercise(named: name)?.id }

    @Test func caseHyphensPluralsAndAbbreviationsDontMatter() {
        #expect(id("DUMBBELL CURLS") == "dumbbell_curl")
        #expect(id("DB curl") == "dumbbell_curl")
        #expect(id("Pull ups") == "pull_up")
        #expect(id("pullup") == "pull_up")
        #expect(id("Triceps push-down") == "triceps_pushdown")
        #expect(id("tricep pushdown") == "triceps_pushdown")
        #expect(id("BB bench press") == "barbell_bench_press")
        #expect(id("KB swings") == "kettlebell_swing")
        #expect(id("EZ curl") == "ez_bar_curl")
        #expect(id("EZ-bar curls") == "ez_bar_curl")
        #expect(id("RDL") == "romanian_deadlift")
        #expect(id("DB RDL") == "dumbbell_romanian_deadlift")
        #expect(id("SA seated row") == "single_arm_seated_row")
        #expect(id("one arm dumbbell row") == "dumbbell_row")
        #expect(id("Farmers carry") == "farmers_carry")
        #expect(id("calves raise standing") == nil)  // word order isn't guessed
        #expect(id("Standing calf raises") == "standing_calf_raise")
        #expect(id("barbell_bench_press") == "barbell_bench_press")
    }

    @Test func aFillerWordIsDroppedOnlyWhenThatFindsOneExercise() {
        #expect(id("Standing DB Bicep Curl") == "dumbbell_curl")
        #expect(id("standing dumbbell curl") == "dumbbell_curl")
        #expect(id("Seated dumbbell bicep curls") == "dumbbell_curl")
        #expect(id("OHP") == "overhead_press")  // "Standing overhead press" with its filler left out
        #expect(id("Seated leg extension") == "leg_extension")
        // The full name exists, so it wins over a stripped one.
        #expect(id("Seated calf raise") == "seated_calf_raise")
        #expect(id("Standing calf raise") == "standing_calf_raise")
        // Stripped it fits two: no guess.
        #expect(id("calf raise") == nil)
        #expect(id("Seated cable curl") == "cable_curl")
    }

    @Test func modifiersThatChangeTheLiftStayDistinct() {
        #expect(id("Incline DB curl") == "incline_dumbbell_curl")
        #expect(id("Dumbbell curl") == "dumbbell_curl")
        #expect(id("Incline dumbbell press") == "incline_dumbbell_press")
        #expect(id("Seated dumbbell press") == "seated_dumbbell_press")  // matched by id, a different lift from the bench
        #expect(id("Preacher dumbbell curl") == nil)
        #expect(id("Standing cable curl") == "cable_curl")
        #expect(id("Reverse dumbbell curl") == nil)
        #expect(id("Bicep curl") == nil)  // could be a barbell, dumbbell or cable curl
        #expect(id("Zottman curl") == nil)
        #expect(id("") == nil)
    }

    @Test func eachLibraryNameFindsItself() {
        for exercise in library.exercises {
            #expect(id(exercise.name) == exercise.id, "\(exercise.name)")
            #expect(id(exercise.name.uppercased()) == exercise.id)
            #expect(id(exercise.id) == exercise.id)
        }
    }

    @Test func matchesAgainstAnyListOfNames() {
        let plan = ["Dumbbell curl", "Incline DB press", "Leg curl"]
        #expect(ExerciseNames.match("standing db bicep curl", among: plan) == 0)
        #expect(ExerciseNames.match("Incline dumbbell press", among: plan) == 1)
        #expect(ExerciseNames.match("Leg curls", among: plan) == 2)
        #expect(ExerciseNames.match("Snatch", among: plan) == nil)
    }

    @Test func searchRanksFullMatchesFirst() {
        let names = library.search("incline curl").map(\.id)
        #expect(names.first == "incline_dumbbell_curl")
        #expect(library.search("zzz").isEmpty)
        #expect(library.search("", muscle: "biceps").allSatisfy { $0.muscles["biceps"] != nil })
        #expect(library.search("curl", limit: 3).count == 3)
    }

    @Test func customExercisesJoinTheLibraryAndSlugItsName() throws {
        #expect(CustomExercise.slug("Cable Crossover, low-to-low") == "custom_cable_crossover_low_to_low")
        let custom = CustomExercise(
            id: "custom_zottman_curl", name: "Zottman curl", primaryMuscles: ["biceps", "forearms"], equipment: "dumbbell")
        let joined = library.adding([custom])
        #expect(joined.exercise("custom_zottman_curl")?.name == "Zottman Curl")
        #expect(joined.exercise(named: "zottman curls")?.id == "custom_zottman_curl")
        #expect(joined.exercise("custom_zottman_curl")?.primaryMuscles == ["biceps", "forearms"])
        #expect(library.adding([custom]).adding([custom]).exercises.count == library.exercises.count + 1)
        #expect(CustomExercise.problem(name: "Zottman curl", muscles: ["biceps"], equipment: "dumbbell") == nil)
        #expect(CustomExercise.problem(name: "Zottman curl", muscles: ["bicepz"], equipment: nil) != nil)
        #expect(CustomExercise.problem(name: "  ", muscles: [], equipment: nil) != nil)
        #expect(CustomExercise.problem(name: "X", muscles: [], equipment: "spaceship") != nil)
        #expect(CustomExercise.normalizedEquipment("EZ bar") == "ez_bar")
    }
}

@Test func titleCaseCapitalizesEachHyphenatedPart() {
    #expect(TitleCase.apply("Single-arm seated row") == "Single-Arm Seated Row")
    #expect(TitleCase.apply("EZ-bar curl") == "EZ-Bar Curl")
    #expect(TitleCase.apply("Low-to-high cable fly") == "Low-to-High Cable Fly")
    #expect(TitleCase.apply("Farmer's carry") == "Farmer's Carry")
    #expect(TitleCase.apply("Calf press on leg press") == "Calf Press on Leg Press")
    #expect(TitleCase.apply("RDL") == "RDL")
}
