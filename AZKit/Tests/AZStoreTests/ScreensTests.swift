import AZMath
import AZModel
import Foundation
import Testing

@testable import AZStore

/// 2026-11-25 is a Wednesday. The 4-day plan is Push Mon, Pull Tue, Legs Thu, Upper Sat.
private let wednesday = "2026-11-25"

/// A finished workout counts as done only with a set in it.
private func finishWithASet(_ store: AZStore, _ workout: Workout) throws {
    try store.logSet(LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: 0, loadKg: 60, reps: 8, rir: 2))
    try store.finishWorkout(workout.id)
}

private func started() throws -> AZStore {
    let store = try AZStore.inMemory()
    var profile = person()
    profile.createdAt = Day.date("2026-11-01") ?? .distantPast
    try store.start(profile, weightKg: 82, today: "2026-11-23")
    return store
}

@Suite struct ScreensTests {
    @Test func weekShowsDoneMissedAndToday() throws {
        let store = try started()
        let push = try #require(try store.plan().first { $0.session.name == "Push" }?.session)
        let workout = try store.startWorkout(push, today: "2026-11-23")
        try finishWithASet(store, workout)
        let week = try store.week(today: wednesday)
        #expect(week.map(\.day).first == "2026-11-23")
        #expect(week.map(\.state) == [.done, .missed, .today, .open, .open, .open, .open])
        #expect(week[3].sessionName == "Legs")
    }

    @Test func onboardingWithoutSexStillSetsATarget() throws {
        let store = try AZStore.inMemory()
        var profile = person()
        profile.sex = nil
        try store.start(profile, weightKg: 77, today: wednesday)
        let kcal = try #require(try store.target(on: wednesday)?.kcal)
        let male = Targets.startingCalories(
            sex: .male, weightKg: 77, heightCm: 180, age: 30, goal: .cut, ratePctPerWeek: profile.targetRatePctPerWeek)
        #expect(kcal > 1_200 && kcal <= male)
    }

    @Test func aMissingTargetIsFilledOnce() throws {
        let store = try AZStore.inMemory()
        try store.save(person())
        try store.save(WeighIn(day: wednesday, kg: 80))
        try store.fillMissingTarget(today: wednesday)
        try store.fillMissingTarget(today: wednesday)
        #expect(try store.all(NutritionTarget.self).count == 1)
    }

    @Test func daysBeforeJoiningArentMissed() throws {
        let store = try AZStore.inMemory()
        var profile = person()
        profile.createdAt = Day.date(wednesday) ?? .now
        try store.start(profile, weightKg: 82, today: wednesday)
        let week = try store.week(today: wednesday)
        #expect(week.prefix(3).map(\.state) == [.open, .open, .today])
        // Sessions before joining still show, so they can be done, but they aren't missed.
        #expect(week.compactMap(\.sessionName) == ["Push", "Pull", "Legs", "Upper"])
    }

    @Test func movedSessionShowsOnItsNewDay() throws {
        let store = try started()
        var upper = try #require(try store.plan().first { $0.session.name == "Upper" }?.session)
        upper.movedToWeekday = 7
        upper.movedUntilDay = "2026-11-29"
        try store.save(upper)
        let week = try store.week(today: wednesday)
        #expect(week[5].sessionName == nil)
        #expect(week[6].state == .movedByDiv)
        let ahead = try store.sessionsAhead(today: wednesday)
        #expect(ahead.map(\.session.name) == ["Legs", "Upper"])
        #expect(ahead.last?.moved == true)
    }

    @Test func todaySessionStaysUntilFinished() throws {
        let store = try started()
        let thursday = "2026-11-26"
        let legs = try #require(try store.todaySession(today: thursday))
        #expect(legs.session.name == "Legs")
        #expect(legs.lines.first?.name == "Back Squat")
        #expect(legs.lines.first?.prescription == "3 × 6-8")
        #expect(legs.minutes > 0)
        #expect(try store.todaySession(today: wednesday) == nil)
        let workout = try store.startWorkout(legs.session, today: thursday)
        #expect(try store.todaySession(today: thursday) != nil)
        try finishWithASet(store, workout)
        #expect(try store.todaySession(today: thursday) == nil)
    }

    @Test func anySessionCanBeDoneOnAnotherDay() throws {
        let store = try started()
        let thursday = "2026-11-26"
        let sessions = try store.weekSessions(today: thursday)
        #expect(sessions.map(\.day) == sessions.map(\.day).sorted())
        let legs = try #require(sessions.first { $0.day == thursday })
        // Friday's session done a day early: Friday shows done, today still has Legs to do.
        let friday = try #require(sessions.first { $0.day > thursday && $0.session.id != legs.session.id })
        let workout = try store.startWorkout(friday.session, today: thursday)
        try finishWithASet(store, workout)
        #expect(try store.weekSessions(today: thursday).first { $0.session.id == friday.session.id }?.done == true)
        #expect(try store.todaySession(today: thursday)?.session.id == legs.session.id)
        let week = try store.week(today: thursday)
        #expect(week.first { $0.day == friday.day }?.state == .done)
        #expect(week.first { $0.day == thursday }?.state == .today)
        #expect(week.first { $0.day == thursday }?.sessionID == legs.session.id)
    }

    @Test func aRestDayIsDoneOnlyOnceItsWorkoutIsFinished() throws {
        let store = try started()
        let pull = try #require(try store.plan().first { $0.session.name == "Pull" }?.session)
        let workout = try store.startWorkout(pull, today: wednesday)
        #expect(try store.week(today: wednesday).first { $0.day == wednesday }?.state == .today)
        try finishWithASet(store, workout)
        #expect(try store.week(today: wednesday).first { $0.day == wednesday }?.state == .done)
    }

    @Test func otherWeeksShowTheirOwnSessions() throws {
        let store = try started()
        let push = try #require(try store.plan().first { $0.session.name == "Push" }?.session)
        // Push done last week, and Upper moved to Sunday for this week only.
        let last = try store.startWorkout(push, today: "2026-11-16")
        try finishWithASet(store, last)
        var upper = try #require(try store.plan().first { $0.session.name == "Upper" }?.session)
        upper.movedToWeekday = 7
        upper.movedUntilDay = "2026-11-29"
        try store.save(upper)

        let lastWeek = try store.week(today: wednesday, weekOf: "2026-11-18")
        #expect(lastWeek.first?.day == "2026-11-16")
        #expect(lastWeek.first?.state == .done)
        #expect(try store.weekSessions(today: wednesday, weekOf: "2026-11-18").first { $0.session.name == "Push" }?.done == true)
        // Last week's Push doesn't count for this week.
        #expect(try store.week(today: wednesday).first?.state != .done)

        let next = try store.weekSessions(today: wednesday, weekOf: "2026-12-02")
        #expect(next.first?.day == "2026-11-30")
        #expect(next.allSatisfy { !$0.done && !$0.moved })
        #expect(try store.week(today: wednesday, weekOf: "2026-12-02").allSatisfy { $0.state == .open })
        #expect(try store.weekSessions(today: wednesday).first { $0.session.name == "Upper" }?.day == "2026-11-29")
    }

    @Test func startingTwiceReusesTheWorkout() throws {
        let store = try started()
        let push = try #require(try store.plan().first?.session)
        let a = try store.startWorkout(push, today: "2026-11-23")
        let b = try store.startWorkout(push, today: "2026-11-23")
        #expect(a.id == b.id)
        // Once finished, starting it again is a new workout.
        try finishWithASet(store, a)
        #expect(try store.startWorkout(push, today: "2026-11-23").id != a.id)
    }

    @Test func foodAddsUpMealsAgainstTheTarget() throws {
        let store = try started()
        try store.save(
            Meal(day: wednesday, name: "Oats", kcal: 400, proteinG: 20, carbsG: 60, fatG: 8, source: .typed),
            Meal(day: wednesday, name: "Gone", kcal: 900, proteinG: 0, carbsG: 0, fatG: 0, source: .typed, removed: true))
        let food = try store.food(on: wednesday)
        let target = try #require(food.targetKcal)
        #expect(food.eatenKcal == 400)
        #expect(food.leftKcal == target - 400)
        #expect(food.meals.map(\.name) == ["Oats"])
        #expect(food.targetByDiv == false)
        let targets = try #require(food.targets)
        #expect(targets.protein == Int((Targets.startingProtein(goal: .cut) * 82).rounded()))
        #expect(targets.fat == Int((Double(target) * 0.25 / 9).rounded()))
    }

    @Test func weightTrendsDown() throws {
        let store = try started()
        try store.save(
            WeighIn(day: "2026-11-24", at: Date(timeIntervalSince1970: 1), kg: 81),
            WeighIn(day: wednesday, at: Date(timeIntervalSince1970: 2), kg: 80))
        let weight = try store.weight(today: wednesday)
        #expect(weight.latestKg == 80)
        #expect(weight.trend.count == 3)
        #expect((weight.changeKg ?? 0) < 0)
        #expect(weight.days == 2)
    }

    @Test func scaleWeightIsTheRawReadings() {
        let summary = WeightSummary(
            trend: [90, 81, 80.8], trendDays: ["a", "b", "c"], readingsKg: [90, 81, 80.2], trendSegments: [0, 1, 1])
        #expect(summary.latestReadingKg == 80.2)
        #expect(summary.scaleChangeKg == -0.8)
        #expect(WeightSummary(trend: [80], readingsKg: [80], trendSegments: [0]).scaleChangeKg == nil)
        #expect(WeightSummary().latestReadingKg == nil)
    }

    @Test func dailyIntakeSumsEachDayAndSkipsRemovedAndEmptyDays() throws {
        let store = try started()
        try store.save(
            Meal(day: wednesday, name: "Oats", kcal: 400, proteinG: 20, carbsG: 60, fatG: 8, source: .typed),
            Meal(day: wednesday, name: "Eggs", kcal: 200, proteinG: 15, carbsG: 1, fatG: 10, source: .typed),
            Meal(day: wednesday, name: "Gone", kcal: 900, proteinG: 0, carbsG: 0, fatG: 0, source: .typed, removed: true),
            Meal(day: "2026-11-01", name: "Old", kcal: 500, proteinG: 30, carbsG: 0, fatG: 0, source: .typed))
        let intake = try store.dailyIntake(since: "2026-11-20")
        #expect(intake == [wednesday: DailyIntake(kcal: 600, proteinG: 35)])
    }

    @Test func volumeCreditsEachMuscleByShare() throws {
        let store = try started()
        let push = try #require(try store.plan().first?.session)
        let workout = try store.startWorkout(push, today: "2026-11-23")
        for i in 0..<3 {
            try store.logSet(
                LoggedSet(workoutID: workout.id, exerciseID: "barbell_bench_press", position: i, loadKg: 80, reps: 8, rir: 2))
        }
        let volume = Dictionary(uniqueKeysWithValues: try store.volume(today: wednesday).map { ($0.muscle.id, $0) })
        #expect(volume["lower_chest"]?.sets == 3)
        #expect(volume["triceps"]?.sets == 1.5)
        #expect(volume["lats"]?.lagging == true)
        #expect(volume["traps"]?.lagging == false)
    }

    @Test func previousSetsComeFromTheLastTime() throws {
        let store = try started()
        let push = try #require(try store.plan().first?.session)
        let old = try store.startWorkout(push, today: "2026-11-16")
        try store.logSet(LoggedSet(workoutID: old.id, exerciseID: "barbell_bench_press", position: 0, loadKg: 80, reps: 8, rir: nil))
        let previous = try store.previousSets(exerciseIDs: ["barbell_bench_press", "face_pull"], before: "2026-11-23")
        #expect(previous["barbell_bench_press"]?.map(\.reps) == [8])
        #expect(previous["face_pull"] == nil)
    }
}
