import AZMath
import AZModel
import Foundation
import Testing

@testable import AZStore

/// 2026-11-25 is a Wednesday. The 4-day plan is Push Mon, Pull Tue, Legs Thu, Upper Sat.
private let wednesday = "2026-11-25"

private func started() throws -> AZStore {
    let store = try AZStore.inMemory()
    var profile = person()
    profile.createdAt = Day.date("2026-10-01") ?? .distantPast
    try store.start(profile, weightKg: 82, today: "2026-10-01")
    return store
}

private func time(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

@Suite struct LoggingTests {
    @Test func aRemovedMealLeavesTheTotalsButStays() throws {
        let store = try started()
        let meal = Meal(day: wednesday, name: "Toast", kcal: 300, proteinG: 10, carbsG: 40, fatG: 9, source: .typed)
        try store.logMeal(meal)
        #expect(try store.food(on: wednesday).eatenKcal == 300)
        try store.removeMeal(meal.id)
        #expect(try store.food(on: wednesday).eatenKcal == 0)
        #expect(try store.all(Meal.self).map(\.removed) == [true])
    }

    @Test func recentMealsPutTheMostLoggedFirst() throws {
        let store = try started()
        try store.save(
            Meal(day: "2026-11-20", at: time(1), name: "Oats", kcal: 400, proteinG: 20, carbsG: 60, fatG: 8, source: .typed),
            Meal(day: "2026-11-21", at: time(2), name: "oats ", kcal: 420, proteinG: 22, carbsG: 60, fatG: 8, source: .typed),
            Meal(day: "2026-11-22", at: time(3), name: "Wrap", kcal: 600, proteinG: 35, carbsG: 50, fatG: 20, source: .photo),
            Meal(day: "2026-11-23", at: time(4), name: "Gone", kcal: 900, proteinG: 0, carbsG: 0, fatG: 0, source: .typed, removed: true))
        let recent = try store.recentMeals()
        #expect(recent.map(\.meal.name) == ["oats ", "Wrap"])
        #expect(recent.map(\.times) == [2, 1])
        #expect(recent[0].similar.kcal == 420)
        #expect(recent[0].similar.loggedTimes == 2)
    }

    @Test func customFoodsAreFoundByNameAndBarcode() throws {
        let store = try started()
        try store.saveCustomFood(
            CustomFood(name: "Mom's Chicken Wrap", servingLabel: "1 wrap", kcal: 450, proteinG: 30, carbsG: 40, fatG: 15, barcode: "123"))
        #expect(try store.customFoods(matching: "chicken WRAP").count == 1)
        #expect(try store.customFoods(matching: "rice").isEmpty)
        #expect(try store.customFood(barcode: "123")?.name == "Mom's Chicken Wrap")
        #expect(try store.customFood(barcode: "999") == nil)
    }

    @Test func customFoodMicrosRoundTripAndComeWithTheLoggedFood() throws {
        let store = try started()
        let wrap = CustomFood(
            name: "chicken wrap", servingLabel: "1 wrap", kcal: 450, proteinG: 30, carbsG: 40, fatG: 15,
            micros: [Micronutrient.fiber.rawValue: 4, Micronutrient.sodium.rawValue: 800])
        try store.saveCustomFood(wrap)
        try store.saveCustomFood(CustomFood(name: "Plain", servingLabel: "1", kcal: 100, proteinG: 1, carbsG: 1, fatG: 1))
        let saved = try #require(try store.customFoods(matching: "wrap").first)
        #expect(saved.name == "Chicken Wrap")
        #expect(saved.micros == wrap.micros)
        #expect(try store.customFoods(matching: "plain").first?.micros == nil)
        let meal = try #require(saved.food.meal(2, .servings, day: wednesday, slot: .lunch))
        #expect(meal.micros == [Micronutrient.fiber.rawValue: 8, Micronutrient.sodium.rawValue: 1600])
    }

    @Test func aMealKeepsItsSlot() throws {
        let store = try started()
        try store.logMeal(Meal(day: wednesday, name: "Eggs", kcal: 200, proteinG: 14, carbsG: 1, fatG: 15, source: .typed, slot: .dinner))
        #expect(try store.meals(on: wednesday).map(\.mealSlot) == [.dinner])
        let eggs = try #require(try store.meals(on: wednesday).first)
        try store.moveMeal(eggs.id, to: .breakfast)
        #expect(try store.meals(on: wednesday).map(\.mealSlot) == [.breakfast])
    }

    @Test func waterAddsUpAndTakesBackTheLastGlass() throws {
        let store = try started()
        try store.logWater(day: wednesday, at: time(100))
        try store.logWater(ml: 500, day: wednesday, at: time(200))
        #expect(try store.food(on: wednesday).waterMl == 750)
        try store.removeLastWater(on: wednesday)
        #expect(try store.water(on: wednesday) == 250)
        #expect(try store.all(WaterLog.self).count == 2)
        #expect(try store.food(on: wednesday).waterGoalMl == 2750)
    }

    @Test func micronutrientsTotalFromTheMealsThatHaveThem() throws {
        let store = try started()
        try store.logMeal(
            Meal(
                day: wednesday, name: "Yogurt", kcal: 150, proteinG: 15, carbsG: 6, fatG: 7, source: .barcode,
                micros: ["sodium": 54, "calcium": 170]))
        try store.logMeal(
            Meal(day: wednesday, name: "Bar", kcal: 200, proteinG: 20, carbsG: 20, fatG: 7, source: .barcode, micros: ["sodium": 200]))
        try store.logMeal(Meal(day: wednesday, name: "Wrap", kcal: 450, proteinG: 30, carbsG: 40, fatG: 15, source: .typed))
        let food = try store.food(on: wednesday)
        #expect(food.micros == ["sodium": 254, "calcium": 170])
        #expect(food.mealsWithMicros == 2)
    }

    @Test func ownTargetsSetMacrosAndWater() throws {
        let store = try started()
        let before = try #require(try store.dailyTargets(on: wednesday))
        #expect(before.source == .onboarding && before.waterMl == 2750)
        try store.setOwnTargets(today: wednesday, kcal: 2200, macros: .grams(protein: 180, carbs: nil, fat: 70), waterMl: 3000)
        let after = try #require(try store.dailyTargets(on: wednesday))
        #expect(after.kcal == 2200 && after.proteinG == 180 && after.fatG == 70 && after.waterMl == 3000 && after.source == .person)
        // Carbs are what's left: 2,200 - 180 x 4 - 70 x 9 = 850 kcal, 213 g (rounded from 212.5).
        #expect(after.carbsG == 212 || after.carbsG == 213)
        #expect(try store.food(on: wednesday).waterGoalMl == 3000)
        // Changing again the same day replaces that day's target instead of stacking.
        try store.setOwnTargets(today: wednesday, kcal: 2100, macros: .grams(protein: 180, carbs: nil, fat: 70), waterMl: 3000)
        #expect(try store.all(NutritionTarget.self).count == 2)
    }

    @Test func macrosAsPercentsAndTheyMustAddUp() throws {
        let store = try started()
        try store.setOwnTargets(
            today: wednesday, kcal: 2000, macros: .percent(MacroSplit(protein: 30, carbs: 40, fat: 30)), waterMl: 2500,
            microGoals: ["fiber": 35, "sodium": 0])
        let t = try #require(try store.dailyTargets(on: wednesday))
        // 30% of 2,000 kcal is 150 g of protein, 40% is 200 g of carbs, 30% is 67 g of fat.
        #expect(t.proteinG == 150 && t.carbsG == 200 && t.fatG == 67)
        #expect(t.macroPercent == MacroSplit(protein: 30, carbs: 40, fat: 30))
        // A goal of 0 is ignored, so sodium keeps its daily value.
        #expect(t.microGoals[.fiber] == 35 && t.microGoals[.sodium] == 2300)
        #expect(throws: TargetProblem.self) {
            try store.setOwnTargets(
                today: wednesday, kcal: 2000, macros: .percent(MacroSplit(protein: 30, carbs: 40, fat: 40)), waterMl: 2500)
        }
    }

    @Test func typedCarbsMustAddUpToTheCalories() throws {
        let store = try started()
        // 150 g protein, 250 g carbs and 60 g fat is 2,340 kcal: 340 over a 2,000 kcal target.
        #expect(throws: TargetProblem.self) {
            try store.setOwnTargets(today: wednesday, kcal: 2000, macros: .grams(protein: 150, carbs: 250, fat: 60), waterMl: 2500)
        }
        try store.setOwnTargets(today: wednesday, kcal: 2000, macros: .grams(protein: 150, carbs: 200, fat: 67), waterMl: 2500)
        #expect(try store.dailyTargets(on: wednesday)?.carbsG == 200)
        #expect(Targets.fit(Targets.MacroPlan(proteinG: 150, carbsG: 200, fatG: 67), kcal: 2000) == .adds)
        #expect(Targets.fit(Targets.MacroPlan(proteinG: 150, carbsG: 200, fatG: 67), kcal: 2300) == .short(297))
    }

    @Test func impossibleTargetsAreRefused() throws {
        let store = try started()
        #expect(throws: TargetProblem.self) {
            try store.setOwnTargets(today: wednesday, kcal: 1000, macros: .grams(protein: 200, carbs: nil, fat: 60), waterMl: 2000)
        }
        #expect(Targets.problems(kcal: 500, proteinG: 100, fatG: 50, waterMl: 100).count == 3)
        // Low but possible is allowed: Div talks it through.
        #expect(Targets.problems(kcal: 1200, proteinG: 120, fatG: 40, waterMl: 2000).isEmpty)
    }

    @Test func aSplitReplacesThePlan() throws {
        let store = try started()
        let spec = PlanSpec(sessions: [
            .init(name: "Legs", weekday: 2, exercises: [.init(exercise: "pendulum_squat", sets: 3, repMin: 6, repMax: 6, loadKg: 20.4)]),
            .init(name: "Pull", weekday: 4, exercises: [.init(exercise: "single_arm_seated_row", sets: 3, repMin: 6, repMax: 6)]),
        ])
        try store.replacePlan(spec)
        try store.setName("Aqeel")
        let plan = try store.plan()
        #expect(plan.map(\.session.name) == ["Legs", "Pull"])
        #expect(plan.map(\.session.weekday) == [2, 4])
        #expect(try store.profile()?.trainingDays == 2 && store.profile()?.name == "Aqeel")
        #expect(throws: PlanProblem.self) {
            try store.replacePlan(
                PlanSpec(sessions: [.init(name: "X", weekday: 1, exercises: [.init(exercise: "nope", sets: 3, repMin: 6, repMax: 8)])]))
        }
    }

    @Test func signingInRestoresEverythingAndKeepsSyncing() throws {
        let mac = try started()
        try mac.logMeal(Meal(day: wednesday, name: "Shawarma", kcal: 700, proteinG: 40, carbsG: 60, fatG: 30, source: .typed))
        // An earlier phone already sent 40 of its writes to this Mac.
        try mac.apply(SyncBatch(rows: [], lastSeq: 40, more: false), from: "phone")

        let phone = try AZStore.inMemory()
        try phone.restore(try mac.snapshot(), phoneSeqOnBridge: try mac.receivedSeq(from: "phone"), from: "bridge")
        #expect(try phone.profile()?.id == mac.profile()?.id)
        #expect(try phone.meals(on: wednesday).map(\.name) == ["Shawarma"])
        #expect(try phone.plan().count == mac.plan().count)
        // Restoring wrote nothing to send back, and the next write is numbered after what the Mac already has.
        #expect(try phone.changes(after: 0).rows.isEmpty)
        try phone.logWater(day: wednesday)
        #expect(try phone.lastSeq() > 40)
        #expect(try phone.changes(after: phone.acknowledgedSeq(by: "bridge")).rows.count == 1)
    }

    @Test func anOpenWorkoutIsFoundUntilItEnds() throws {
        let store = try started()
        let session = try #require(try store.plan().first?.session)
        #expect(try store.openWorkout(today: wednesday) == nil)
        let workout = try store.startWorkout(session, today: wednesday)
        #expect(try store.openWorkout(today: wednesday)?.id == workout.id)
        try store.finishWorkout(workout.id)
        #expect(try store.openWorkout(today: wednesday) == nil)
    }

    @Test func aPerformedSetCanBeCorrected() throws {
        let store = try started()
        let session = try #require(try store.plan().first?.session)
        #expect(try store.loggedWorkout(sessionID: session.id, today: wednesday) == nil)
        let workout = try store.startWorkout(session, today: wednesday)
        let set = LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: 0, loadKg: 80, reps: 8, rir: 2)
        try store.logSet(set)
        try store.finishWorkout(workout.id)
        let before = try store.lastSeq()
        try store.correctSet(set.id, loadKg: 82.5, reps: 6, rir: nil)
        let logged = try #require(try store.loggedWorkout(sessionID: session.id, today: wednesday))
        #expect(logged.sets.map(\.loadKg) == [82.5] && logged.sets.map(\.reps) == [6] && logged.sets.map(\.rir) == [nil])
        // The same row, sent to the Mac as a change.
        #expect(logged.sets.map(\.id) == [set.id])
        #expect(try store.changes(after: before).rows.map(\.table) == ["logged_set"])
        #expect(throws: SetProblem.self) { try store.correctSet(set.id, loadKg: 80, reps: 0, rir: nil) }
    }

    @Test func healthWeighInsImportOnce() throws {
        let store = try AZStore.inMemory()
        let a = WeighIn(day: "2026-11-24", at: time(1), kg: 81.2, source: .health)
        let b = WeighIn(day: wednesday, at: time(2), kg: 80.9, source: .health)
        let typo = WeighIn(day: wednesday, at: time(3), kg: 8.09, source: .health)
        #expect(try store.importWeighIns([a, b, typo]) == 2)
        #expect(try store.importWeighIns([a, b]) == 0)
        #expect(try store.all(WeighIn.self).count == 2)
        #expect(try store.latestWeighIn()?.source == .health)
    }

    @Test func weighInsShowInTheTrendAndTheWeeks() throws {
        let store = try started()
        // Onboarding weighed 82 on Oct 1. Then two weeks ago, last week and this week.
        try store.logWeighIn(kg: 82, day: "2026-11-10", at: time(1))
        try store.logWeighIn(kg: 81, day: "2026-11-17", at: time(2))
        try store.logWeighIn(kg: 80, day: wednesday, at: time(3))
        #expect(try store.latestWeighIn()?.kg == 80)
        #expect(try store.all(WeighIn.self).allSatisfy { $0.source == .manual })

        let weeks = try store.weeklyChanges(today: wednesday, weeks: 4)
        #expect(weeks.map(\.weekStart) == ["2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23"])
        // No weigh-in the first week; the second follows a gap of over 30 days from October, so it has no change.
        #expect(weeks[0].kg == nil && weeks[1].kg == nil)
        #expect((weeks[2].kg ?? 0) < 0 && (weeks[3].kg ?? 0) < 0)
        #expect(!weeks.contains { $0.divChangedTarget })
    }

    @Test func aLongGapRestartsTheTrendInsteadOfFakingALoss() throws {
        let store = try started()
        try store.logWeighIn(kg: 91, day: "2025-09-09", at: time(1))  // 200.6 lb
        let readings: [(String, Double)] = [
            ("2026-11-08", 78.5), ("2026-11-09", 77.9), ("2026-11-10", 78.2), ("2026-11-11", 77.6), ("2026-11-12", 77.8),
            ("2026-11-16", 77.4), ("2026-11-17", 77.7), ("2026-11-18", 77.1), ("2026-11-19", 77.3), ("2026-11-23", 77.0),
            ("2026-11-24", 77.2), (wednesday, 76.8),
        ]
        // Four identical rows from Health on the first day.
        for i in 0..<4 { try store.logWeighIn(kg: 78.5, day: "2026-11-08", at: time(Double(10 + i))) }
        for (i, r) in readings.enumerated() { try store.logWeighIn(kg: r.1, day: r.0, at: time(Double(20 + i))) }

        let weeks = try store.weeklyChanges(today: wednesday, weeks: 4)
        for week in weeks { #expect(abs(week.kg ?? 0) < 1.0, "fake change in \(week.weekStart): \(week.kg ?? 0)") }
        #expect(weeks.first { $0.weekStart == "2026-11-02" }?.kg == nil)

        let weight = try store.weight(today: wednesday, days: nil)
        #expect(weight.trend.first == 91 && weight.trendSegments.first == 0)  // the oldest reading
        let restart = try #require(weight.trendDays.firstIndex(of: "2026-11-08"))
        #expect(weight.trend[restart] == 78.5 && weight.trendSegments[restart] > weight.trendSegments[0])
        // Duplicates collapse: 1 old + 12 readings + 1 onboarding at most.
        #expect(weight.trendDays.filter { $0 == "2026-11-08" }.count <= 2)
        #expect(abs(weight.changeKg ?? 0) < 3 && weight.days <= 30)
    }

    @Test func weightCanCoverEveryWeighIn() throws {
        let store = try started()
        try store.logWeighIn(kg: 90, day: "2025-01-01", at: time(1))
        try store.logWeighIn(kg: 82, day: wednesday, at: time(2))
        #expect(try store.weight(today: wednesday).trendDays == [wednesday])
        // `start` saved the onboarding weight too.
        #expect(try store.weight(today: wednesday, days: nil).trendDays.first == "2025-01-01")
    }

    @Test func targetHistoryShowsDivsChangeAndUndo() throws {
        let store = try started()
        let before = try #require(try store.targetHistory(today: wednesday))
        #expect(before.previous == nil && before.change == nil)
        let saved = try store.record(
            [Checked(item: Proposal(.setCalorieTarget(newKcal: before.current.kcal + 150), reason: "Losing too fast."), verdict: .apply)],
            job: "weekly_review", today: "2026-11-23")
        let after = try #require(try store.targetHistory(today: wednesday))
        #expect(after.current.kcal == before.current.kcal + 150)
        #expect(after.previous?.kcal == before.current.kcal)
        #expect(after.change?.proposal.reason == "Losing too fast.")
        #expect(try store.weeklyChanges(today: wednesday, weeks: 1).first?.divChangedTarget == true)
        try store.undo(saved[0].id)
        #expect(try store.target(on: wednesday)?.kcal == before.current.kcal)
    }

    @Test func liftTrendsFollowEachDaysBestSet() throws {
        let store = try started()
        let push = try #require(try store.plan().first { $0.session.name == "Push" }?.session)
        for (day, load) in [("2026-11-16", 80.0), ("2026-11-23", 85.0)] {
            let workout = try store.startWorkout(push, today: day)
            try store.logSet(
                LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: 0, loadKg: load, reps: 8, rir: 2))
            try store.logSet(
                LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: 1, loadKg: load - 10, reps: 8, rir: 2))
        }
        let lifts = try store.liftTrends(today: wednesday)
        let bench = try #require(lifts.first)
        #expect(bench.name == "Barbell Bench Press" || bench.exerciseID == "barbell_bench_press")
        #expect(bench.bestDay == "2026-11-23")
        #expect(bench.best.loadKg == 85)
        #expect(bench.points.count == 2)
        #expect(bench.e1rmKg == ((Strength.e1rm(loadKg: 85, reps: 8, rir: 2)) * 10).rounded() / 10)
        #expect((bench.changeKg ?? 0) > 0)
    }

    @Test func swappingAndSwappingBack() throws {
        let store = try started()
        let from = try #require(try store.plan().flatMap { $0.exercises }.first?.exerciseID)
        let count = try store.plannedUses(of: from).count
        #expect(count > 0)
        try store.swapExercise(from, to: "landmine_press")
        let swapped = try store.plannedUses(of: "landmine_press")
        #expect(swapped.count == count)
        #expect(swapped.allSatisfy { $0.row.swappedFromID == from && $0.row.swapEndsDay == nil })
        try store.swapExercise("landmine_press", to: from)
        #expect(try store.plannedUses(of: from).allSatisfy { $0.row.swappedFromID == nil })
    }

    @Test func divSwapFindsTheChangeThatStillStands() throws {
        let store = try started()
        let from = try #require(try store.plan().flatMap { $0.exercises }.first?.exerciseID)
        let name = try #require(Library.standard.exercise(from)?.name)
        let saved = try store.record(
            [Checked(item: Proposal(.swapExercise(from: name, to: "Landmine press", weeks: 2), reason: "Shoulder."), verdict: .apply)],
            job: "chat", today: wednesday)
        #expect(try store.divSwap(into: "landmine_press")?.id == saved[0].id)
        try store.undo(saved[0].id)
        #expect(try store.divSwap(into: "landmine_press") == nil)
    }

    @Test func latestMeasurementsCompareWithTheOneBefore() throws {
        let store = try started()
        try store.save(
            BodyMeasurement(day: "2026-11-01", site: .waist, cm: 84),
            BodyMeasurement(day: "2026-11-20", site: .waist, cm: 82.5),
            BodyMeasurement(day: "2026-11-20", site: .chest, cm: 104))
        let readings = try store.latestMeasurements()
        #expect(readings.map(\.latest.site) == [.waist, .chest])
        #expect(readings[0].changeCm == -1.5)
        #expect(readings[1].changeCm == nil)
    }

    @Test func memoriesAndAutonomy() throws {
        let store = try started()
        let old = Memory(text: "Right knee: no deep lunges", source: .onboarding, createdAt: time(1))
        let new = Memory(text: "Short answers", source: .chat, createdAt: time(2))
        try store.save(old, new)
        #expect(try store.memories().map(\.text) == ["Short answers", "Right knee: no deep lunges"])
        try store.forget(new.id)
        #expect(try store.memories().map(\.id) == [old.id])
        try store.setAutonomy(.allOn)
        #expect(try store.profile()?.autonomy == .allOn)
    }
}
