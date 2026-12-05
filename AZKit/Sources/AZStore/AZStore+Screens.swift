import AZMath
import AZModel
import Foundation
import GRDB

// What the app's screens show, built from the database. Views stay thin: they format these, nothing more.

/// One day in the week strip.
public struct WeekDay: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// A workout was logged.
        case done
        /// Nothing logged and nothing missed: a rest day, or a session still to come.
        case open
        /// A planned session's day passed without a workout.
        case missed
        case today
        /// A session Div moved here for this week.
        case movedByDiv
    }

    public var day: String
    /// Day of the month.
    public var date: Int
    public var state: State
    public var sessionName: String?
    public var sessionID: UUID?
}

/// A set can't be saved with these numbers.
public struct SetProblem: Error, Equatable {}

/// A planned session as a card shows it.
public struct SessionPreview: Sendable, Equatable {
    public struct Line: Sendable, Equatable, Identifiable {
        public var id: UUID
        public var loadKg: Double?
        public var exerciseID: String
        public var name: String
        public var sets: Int
        public var repMin: Int
        public var repMax: Int
        /// The exercise's name before Div swapped this one in.
        public var swappedFrom: String?
        /// Its `Library` ID.
        public var swappedFromID: String?
        /// Reps to leave in the tank. Nil is the default, 2.
        public var targetRIR: Double? = nil

        /// The target in use.
        public var effectiveTargetRIR: Double { targetRIR ?? PlannedExercise.defaultTargetRIR }

        /// "6-8", or "8" when the range is one number.
        public var reps: String { repMin == repMax ? "\(repMin)" : "\(repMin)-\(repMax)" }
        /// "3 × 6-8", with " · RIR 1" when the target isn't the default.
        public var prescription: String {
            let base = "\(sets) × \(reps)"
            guard let rir = targetRIR, rir != PlannedExercise.defaultTargetRIR else { return base }
            return base + " · RIR \(Int(rir))"
        }
    }

    public var session: PlannedSession
    public var day: String
    public var lines: [Line]
    /// Moved here by Div for this week.
    public var moved: Bool
    /// Finished this week, on any day.
    public var done = false

    /// A rough length: 2.5 minutes a set, rounded to 5.
    public var minutes: Int { Int((Double(lines.reduce(0) { $0 + $1.sets }) * 2.5 / 5).rounded()) * 5 }
}

/// The day's targets as the targets screen shows them. Macros are nil without a weigh-in (protein is per kg) unless the
/// targets are set as percents.
public struct DailyTargets: Sendable, Equatable {
    public var kcal: Int
    public var proteinG: Int?
    public var carbsG: Int?
    public var fatG: Int?
    public var waterMl: Int
    public var source: NutritionTarget.Source
    public var weightKg: Double?
    /// Set when the macros are shares of calories, rather than grams.
    public var macroPercent: MacroSplit?
    /// Every micronutrient's goal: the person's own, or the daily value.
    public var microGoals: [Micronutrient: Double]
}

/// The macros as the person typed them: grams (carbs optional, left as what calories leave) or percents of calories.
public enum MacroEntry: Sendable, Equatable {
    case grams(protein: Int, carbs: Int?, fat: Int)
    case percent(MacroSplit)
}

/// Targets that can't be saved, and why.
public struct TargetProblem: Error, Equatable {
    public var problems: [String]
}

/// Today's food against the target.
public struct FoodSummary: Sendable, Equatable {
    public var targetKcal: Int?
    /// The current target came from Div.
    public var targetByDiv: Bool
    public var eatenKcal: Int
    public var eaten: (protein: Int, carbs: Int, fat: Int)
    public var targets: (protein: Int, carbs: Int, fat: Int)?
    public var meals: [Meal]
    /// Micronutrient totals from the meals that came with them, keyed by `Micronutrient.rawValue`.
    public var micros: [String: Double] = [:]
    /// How many of the day's meals had micronutrients, so a low total can be read for what it is.
    public var mealsWithMicros = 0
    /// Taken supplements that counted toward `micros` (already included in it).
    public var supplementsCounted = 0
    /// The supplements ticked as taken that day, with the time each was ticked.
    public var takenSupplements: [TakenSupplement] = []
    public var supplementsTaken: Int { takenSupplements.count }
    /// The person said this is everything they ate (`FoodDay.complete`).
    public var dayComplete: Bool?
    public var waterMl = 0.0
    public var waterGoalMl = 0.0
    /// Each micronutrient's goal for the day.
    public var microGoals: [Micronutrient: Double] = [:]

    public var leftKcal: Int? { targetKcal.map { $0 - eatenKcal } }
    public var fraction: Double {
        guard let targetKcal, targetKcal > 0 else { return 0 }
        return min(1, Double(eatenKcal) / Double(targetKcal))
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.targetKcal == b.targetKcal && a.targetByDiv == b.targetByDiv && a.eatenKcal == b.eatenKcal && a.eaten == b.eaten
            && a.targets?.protein == b.targets?.protein && a.targets?.carbs == b.targets?.carbs && a.targets?.fat == b.targets?.fat
            && a.meals == b.meals && a.micros == b.micros && a.supplementsCounted == b.supplementsCounted
            && a.takenSupplements == b.takenSupplements && a.dayComplete == b.dayComplete
            && a.waterMl == b.waterMl
            && a.waterGoalMl == b.waterGoalMl
    }
}

/// What was eaten in a day.
public struct DailyIntake: Sendable, Equatable {
    public var kcal: Double
    public var proteinG: Double

    public init(kcal: Double, proteinG: Double) {
        self.kcal = kcal
        self.proteinG = proteinG
    }
}

/// The scale at a glance.
public struct WeightSummary: Sendable, Equatable {
    public var latestKg: Double?
    /// Trend change from the first weigh-in in the window to now.
    public var changeKg: Double?
    /// Days the change covers.
    public var days: Int
    /// The trend, oldest first, for a sparkline.
    public var trend: [Double]
    /// The day of each `trend` point.
    public var trendDays: [String]
    /// The scale reading behind each `trend` point.
    public var readingsKg: [Double]
    /// The restart each `trend` point belongs to: the trend starts afresh after a long gap, so a change in the number
    /// means a gap, not a step.
    public var trendSegments: [Int]

    public init(
        latestKg: Double? = nil, changeKg: Double? = nil, days: Int = 0, trend: [Double] = [], trendDays: [String] = [],
        readingsKg: [Double] = [], trendSegments: [Int] = []
    ) {
        self.readingsKg = readingsKg
        self.trendSegments = trendSegments
        self.latestKg = latestKg
        self.changeKg = changeKg
        self.days = days
        self.trend = trend
        self.trendDays = trendDays
    }

    /// The newest scale reading in the window.
    public var latestReadingKg: Double? { readingsKg.last }

    /// Scale change from the first reading of the latest stretch (no gap restart) to the newest, rounded to 0.1.
    /// Nil with a single reading.
    public var scaleChangeKg: Double? {
        guard readingsKg.count == trendSegments.count, let segment = trendSegments.last else { return nil }
        let stretch = zip(trendSegments, readingsKg).filter { $0.0 == segment }.map(\.1)
        guard let first = stretch.first, let last = stretch.last, stretch.count > 1 else { return nil }
        return ((last - first) * 10).rounded() / 10
    }
}

/// Hard sets a muscle got this week, credited by the library's share for each exercise.
public struct MuscleVolume: Sendable, Equatable {
    public var muscle: Muscle
    public var sets: Double
    /// Under the muscle's minimum while it has one.
    public var lagging: Bool { muscle.minSetsPerWeek > 0 && sets < Double(muscle.minSetsPerWeek) }
}

extension AZStore {
    /// Monday of the week `day` is in.
    public static func monday(of day: String) -> String {
        Day.adding(1 - (Day.weekday(day) ?? 1), to: day)
    }

    /// The seven days Monday to Sunday of the week `weekOf` is in (this week when nil), with each day's state as of
    /// `today`.
    public func week(today: String, weekOf: String? = nil) throws -> [WeekDay] {
        let monday = Self.monday(of: weekOf ?? today)
        let sessions = try writer.read { db in try PlannedSession.fetchAll(db) }
        let workouts = try writer.read { db in
            try Workout.filter(
                Column("day") >= monday && Column("day") <= Day.adding(6, to: monday) && Column("skipped") == false
            )
            // Finished counts only with a set left; one still open stays, sets or not.
            .filter(sql: "(ended_at IS NULL OR \(Self.hasLiveSets))")
            .fetchAll(db)
        }
        let worked = Set(workouts.filter { $0.endedAt != nil }.map(\.day))
        let finished = Set(workouts.filter { $0.endedAt != nil }.compactMap(\.plannedSessionID))
        // Days before the plan existed can't be missed.
        let joined = try profile().map { Day.string($0.createdAt) } ?? monday
        return (0..<7).map { offset in
            let day = Day.adding(offset, to: monday)
            let weekday = offset + 1
            let session = sessions.first { $0.weekday(on: day) == weekday }
            let moved = session.map { $0.weekday(on: day) != $0.weekday } ?? false
            // A planned day is done when its session is, on whatever day it was done.
            let done = session.map { finished.contains($0.id) } ?? worked.contains(day)
            let state: WeekDay.State =
                if done { .done } else if day == today { .today } else if session != nil && day < today && day >= joined {
                    .missed
                } else if moved { .movedByDiv } else { .open }
            let date = Int(day.suffix(2)) ?? 0
            return WeekDay(day: day, date: date, state: state, sessionName: session?.name, sessionID: session?.id)
        }
    }

    /// Every planned session in the week `weekOf` is in (this week when nil), Monday to Sunday, on the day it falls
    /// and marked done once finished that week.
    public func weekSessions(today: String, weekOf: String? = nil, library: Library = .standard) throws -> [SessionPreview] {
        let library = try withCustomExercises(library)
        let plan = try plan()
        let monday = Self.monday(of: weekOf ?? today)
        let finished = try writer.read { db in
            try Workout.filter(
                Column("day") >= monday && Column("day") <= Day.adding(6, to: monday) && Column("skipped") == false
                    && Column("ended_at") != nil
            )
            // Finished with no set left (none logged, or all deleted) isn't done.
            .filter(sql: Self.hasLiveSets)
            .fetchAll(db)
        }
        let done = Set(finished.compactMap(\.plannedSessionID))
        return plan.map { session, exercises in
            let weekday = session.weekday(on: weekOf.map { _ in monday } ?? today)
            let lines = exercises.map { row in
                SessionPreview.Line(
                    id: row.id, loadKg: row.loadKg, exerciseID: row.exerciseID,
                    name: library.exercise(row.exerciseID)?.name ?? row.exerciseID, sets: row.sets,
                    repMin: row.repMin, repMax: row.repMax,
                    swappedFrom: row.swappedFromID.map { library.exercise($0)?.name ?? $0 }, swappedFromID: row.swappedFromID,
                    targetRIR: row.targetRIR)
            }
            return SessionPreview(
                session: session, day: Day.adding(weekday - 1, to: monday), lines: lines, moved: weekday != session.weekday,
                done: done.contains(session.id))
        }
        .sorted { $0.day < $1.day }
    }

    /// Planned sessions from `today` to Sunday, in order.
    public func sessionsAhead(today: String, library: Library = .standard) throws -> [SessionPreview] {
        try weekSessions(today: today, library: library).filter { $0.day >= today }
    }

    /// Today's session, if one is planned and not yet finished. A started workout keeps it here so it can be resumed.
    public func todaySession(today: String, library: Library = .standard) throws -> SessionPreview? {
        try weekSessions(today: today, library: library).first { $0.day == today && !$0.done }
    }

    /// The target in force on `day`: the latest one starting on or before it.
    /// Everything the targets screen shows for `day`: calories, the macros in grams, water and micronutrient goals.
    public func dailyTargets(on day: String) throws -> DailyTargets? {
        guard let target = try target(on: day) else { return nil }
        let weight = try latestWeighIn()?.kg
        let plan = Targets.macroPlan(for: target, weightKg: weight)
        return DailyTargets(
            kcal: target.kcal, proteinG: plan?.proteinG, carbsG: plan?.carbsG, fatG: plan?.fatG,
            waterMl: target.waterMl ?? Int(Targets.waterMl(weightKg: weight)), source: target.source, weightKg: weight,
            macroPercent: target.macroPercent, microGoals: Self.microGoals(target))
    }

    static func microGoals(_ target: NutritionTarget?) -> [Micronutrient: Double] {
        Dictionary(uniqueKeysWithValues: Micronutrient.allCases.map { ($0, Targets.microGoal($0, overrides: target?.microGoals)) })
    }

    /// The person's own targets, from today. Grams: protein is typed in grams and kept per kg of body weight, so it
    /// follows the scale. Percents: the grams come from the shares. Throws `TargetProblem` for impossible numbers and
    /// for macros that don't add up to the calories; unusual ones are saved (Div talks them through).
    @discardableResult
    public func setOwnTargets(
        today: String, kcal: Int, macros: MacroEntry, waterMl: Int, microGoals: [String: Double]? = nil
    ) throws -> NutritionTarget {
        let overrides = microGoals?.filter { key, value in Micronutrient(rawValue: key) != nil && value > 0 }
        var problems: [String] = []
        var plan: Targets.MacroPlan?
        var split: MacroSplit?
        var typed: (protein: Int, carbs: Int?, fat: Int)?
        switch macros {
        case .percent(let shares):
            problems += Targets.percentProblems(shares)
            if problems.isEmpty {
                split = shares
                plan = Targets.percentPlan(kcal: kcal, shares)
            }
        case .grams(let protein, let carbs, let fat):
            typed = (protein, carbs, fat)
            problems += Targets.problems(kcal: kcal, proteinG: protein, fatG: fat, waterMl: waterMl)
            if problems.isEmpty, let carbs {
                let typedPlan = Targets.MacroPlan(proteinG: protein, carbsG: carbs, fatG: fat)
                switch Targets.fit(typedPlan, kcal: kcal) {
                case .adds: break
                case .over(let by):
                    problems.append(
                        "Protein, carbs and fat add up to \(typedPlan.kcal) kcal, \(by) more than your \(kcal). Change one of them.")
                case .short(let by):
                    problems.append(
                        "Protein, carbs and fat add up to \(typedPlan.kcal) kcal, \(by) less than your \(kcal). Change one of them.")
                }
            }
        }
        guard problems.isEmpty else { throw TargetProblem(problems: problems) }
        guard let weight = try latestWeighIn()?.kg, weight > 0 else {
            throw TargetProblem(problems: ["Weigh in first: protein is set per kg."])
        }
        return try writer.write { db in
            let existing = try NutritionTarget.filter(Column("start_day") == today).fetchOne(db)
            var target = NutritionTarget(
                id: existing?.id ?? UUID(), startDay: today, kcal: kcal, proteinGPerKg: 0, source: .person, waterMl: waterMl,
                microGoals: overrides?.isEmpty == false ? overrides : nil)
            if let split {
                target.macroPercent = split
                target.proteinGPerKg = ((Double(plan?.proteinG ?? 0) / weight) * 100).rounded() / 100
            } else if let typed {
                target.proteinGPerKg = (Double(typed.protein) / weight * 100).rounded() / 100
                target.fatG = typed.fat
                target.carbsG = typed.carbs
            }
            try target.save(db)
            return target
        }
    }

    public func target(on day: String) throws -> NutritionTarget? {
        try writer.read { db in
            try NutritionTarget.filter(Column("start_day") <= day).order(Column("start_day").desc).fetchOne(db)
        }
    }

    /// Calories and protein eaten on each day since `day` (inclusive), for days with something logged.
    public func dailyIntake(since day: String) throws -> [String: DailyIntake] {
        let meals = try writer.read { db in try Meal.filter(Column("day") >= day && Column("removed") == false).fetchAll(db) }
        var out: [String: DailyIntake] = [:]
        for meal in meals {
            var total = out[meal.day] ?? DailyIntake(kcal: 0, proteinG: 0)
            total.kcal += meal.kcal
            total.proteinG += meal.proteinG
            out[meal.day] = total
        }
        return out
    }

    public func latestWeighIn() throws -> WeighIn? {
        try writer.read { db in try WeighIn.order(Column("day").desc, Column("at").desc).fetchOne(db) }
    }

    public func food(on day: String) throws -> FoodSummary {
        let meals = try meals(on: day)
        let target = try target(on: day)
        let weight = try latestWeighIn()?.kg
        let eaten = (
            protein: Int(meals.reduce(0) { $0 + $1.proteinG }.rounded()), carbs: Int(meals.reduce(0) { $0 + $1.carbsG }.rounded()),
            fat: Int(meals.reduce(0) { $0 + $1.fatG }.rounded())
        )
        let plan = target.flatMap { Targets.macroPlan(for: $0, weightKg: weight) }
        let targets = plan.map { (protein: $0.proteinG, carbs: $0.carbsG, fat: $0.fatG) }
        let supplements = try supplementMicros(on: day)
        return FoodSummary(
            targetKcal: target?.kcal, targetByDiv: target?.source == .div, eatenKcal: Int(meals.reduce(0) { $0 + $1.kcal }.rounded()),
            eaten: eaten, targets: targets, meals: meals,
            micros: Micronutrient.total(meals.map(\.micros) + [supplements.micros]),
            mealsWithMicros: meals.count { $0.micros != nil }, supplementsCounted: supplements.counted,
            takenSupplements: try takenSupplements(on: day),
            dayComplete: try writer.read { db in try FoodDay.fetchOne(db, key: day)?.complete }, waterMl: try water(on: day),
            waterGoalMl: target?.waterMl.map(Double.init) ?? Targets.waterMl(weightKg: weight),
            microGoals: Self.microGoals(target))
    }

    /// The trend weight over the last `days` days (every weigh-in when nil).
    public func weight(today: String, days: Int? = 21) throws -> WeightSummary {
        let all = try writer.read { db in try WeighIn.order(Column("day"), Column("at")).fetchAll(db) }
        let since = days.map { Day.adding(-$0, to: today) } ?? ""
        // One trend over every weigh-in (it restarts after a long gap), then the window.
        let window = WeightTrend.series(all.map { (day: $0.day, kg: $0.kg) }).filter { $0.day >= since }
        // The change and its span run over the latest stretch of weigh-ins, never across a gap.
        let latest = window.filter { $0.segment == window.last?.segment }
        let span =
            if let first = latest.first.flatMap({ Day.date($0.day) }), let last = latest.last.flatMap({ Day.date($0.day) }) {
                Calendar.current.dateComponents([.day], from: first, to: last).day ?? 0
            } else { 0 }
        let change: Double? =
            if let first = latest.first, let last = latest.last, latest.count > 1 {
                ((last.trendKg - first.trendKg) * 10).rounded() / 10
            } else { nil }
        return WeightSummary(
            latestKg: all.last?.kg, changeKg: change, days: span, trend: window.map(\.trendKg), trendDays: window.map(\.day),
            readingsKg: window.map(\.kg), trendSegments: window.map(\.segment))
    }

    /// Div's changes from the last `days` days, newest first.
    public func recentChanges(today: String, days: Int = 7) throws -> [DivChange] {
        let since = Day.date(Day.adding(-days, to: today)) ?? .distantPast
        return try writer.read { db in
            try DivChange.filter(Column("created_at") >= since).order(Column("created_at").desc).fetchAll(db)
        }
    }

    /// Sets per muscle this week (Monday to `today`), in the library's muscle order.
    public func volume(today: String, library: Library = .standard) throws -> [MuscleVolume] {
        let library = try withCustomExercises(library)
        let monday = Self.monday(of: today)
        let sets = try writer.read { db in
            let workouts = try Workout.filter(Column("day") >= monday && Column("day") <= today && Column("skipped") == false)
                .fetchAll(db).map { $0.id.uuidString.lowercased() }
            return try LoggedSet.filter(workouts.contains(Column("workout_id")) && Column("discarded") == false).fetchAll(db)
        }
        var totals: [String: Double] = [:]
        for set in sets {
            for (muscle, share) in library.exercise(set.exerciseID)?.muscles ?? [:] { totals[muscle, default: 0] += share }
        }
        return library.muscles.map { MuscleVolume(muscle: $0, sets: totals[$0.id] ?? 0) }
    }

    // MARK: Logging a workout

    /// Today's unfinished workout for a session, or a new one: a second start resumes it, and starting a finished one again
    /// begins a new workout. Logged data is never deleted.
    public func startWorkout(_ session: PlannedSession, today: String, now: Date = .now) throws -> Workout {
        try writer.write { db in
            if let open = try Workout.filter(
                Column("planned_session_id") == session.id.uuidString.lowercased() && Column("day") == today
                    && Column("skipped") == false && Column("ended_at") == nil
            ).fetchOne(db) {
                return open
            }
            let workout = Workout(plannedSessionID: session.id, name: session.name, day: today, startedAt: now)
            try workout.insert(db)
            return workout
        }
    }

    public func logSet(_ set: LoggedSet) throws {
        try save(set)
    }

    /// Corrects a logged set to what was actually lifted. The same row, so it syncs as a change and nothing logged
    /// is lost.
    public func correctSet(_ id: UUID, loadKg: Double, reps: Int, rir: Double?) throws {
        guard reps > 0, reps <= 200, loadKg >= 0, loadKg <= 1000 else { throw SetProblem() }
        try writer.write { db in
            guard var set = try LoggedSet.fetchOne(db, key: id.uuidString.lowercased()) else { return }
            set.loadKg = loadKg
            set.reps = reps
            set.rir = rir
            try set.update(db)
        }
    }

    /// Deletes a set as a status: the row stays, every stat leaves it out, and it syncs as a change.
    public func discardSet(_ id: UUID) throws { try setDiscarded(id, true) }

    /// Undoes `discardSet`.
    public func restoreSet(_ id: UUID) throws { try setDiscarded(id, false) }

    private func setDiscarded(_ id: UUID, _ discarded: Bool) throws {
        try writer.write { db in
            guard var set = try LoggedSet.fetchOne(db, key: id.uuidString.lowercased()), set.discarded != discarded else { return }
            set.discarded = discarded
            try set.update(db)
        }
    }

    /// Deletes every set of one exercise in one workout (or of the whole workout when `exerciseID` is nil), as a status in
    /// one transaction. Returns exactly the ids it changed, so a set deleted earlier isn't brought back by the undo.
    public func discardSets(in workout: UUID, exerciseID: String? = nil) throws -> [UUID] {
        try writer.write { db in
            var request = LoggedSet.filter(Column("workout_id") == workout.uuidString.lowercased() && Column("discarded") == false)
            if let exerciseID { request = request.filter(Column("exercise_id") == exerciseID) }
            var changed: [UUID] = []
            for var set in try request.fetchAll(db) {
                set.discarded = true
                try set.update(db)
                changed.append(set.id)
            }
            return changed
        }
    }

    /// Undoes `discardSets` for exactly those ids, in one transaction.
    public func restoreSets(_ ids: [UUID]) throws {
        try writer.write { db in
            for id in ids {
                guard var set = try LoggedSet.fetchOne(db, key: id.uuidString.lowercased()), set.discarded else { continue }
                set.discarded = false
                try set.update(db)
            }
        }
    }

    /// A workout whose sets were all deleted: it had some, and none are left. Not a workout that never had any.
    static let emptiedWorkout =
        "(EXISTS (SELECT 1 FROM logged_set s WHERE s.workout_id = workout.id AND s.discarded = 1) "
        + "AND NOT EXISTS (SELECT 1 FROM logged_set s WHERE s.workout_id = workout.id AND s.discarded = 0))"

    /// A workout with at least one set that hasn't been deleted. What makes a finished workout count as done.
    static let hasLiveSets = "EXISTS (SELECT 1 FROM logged_set s WHERE s.workout_id = workout.id AND s.discarded = 0)"

    /// This week's latest workout of a planned session that has sets, finished or not, with its sets in order.
    public func loggedWorkout(sessionID: UUID, today: String) throws -> (workout: Workout, sets: [LoggedSet])? {
        let monday = Day.adding(1 - (Day.weekday(today) ?? 1), to: today)
        let workouts = try writer.read { db in
            try Workout.filter(
                Column("planned_session_id") == sessionID.uuidString.lowercased() && Column("day") >= monday
                    && Column("day") <= today && Column("skipped") == false
            )
            .order(Column("day").desc, Column("started_at").desc).fetchAll(db)
        }
        for workout in workouts {
            let sets = try sets(in: workout.id)
            if !sets.isEmpty { return (workout, sets) }
        }
        return nil
    }

    /// Every workout of a planned session, newest first, each with its sets that haven't been deleted. A workout with
    /// none left (all deleted) is left out. Across weeks, so doing a session again keeps the earlier log.
    public func loggedWorkouts(sessionID: UUID, limit: Int? = nil) throws -> [(workout: Workout, sets: [LoggedSet])] {
        let workouts = try writer.read { db in
            try Workout.filter(Column("planned_session_id") == sessionID.uuidString.lowercased() && Column("skipped") == false)
                .order(Column("day").desc, Column("started_at").desc).fetchAll(db)
        }
        var out: [(workout: Workout, sets: [LoggedSet])] = []
        for workout in workouts {
            let sets = try sets(in: workout.id)
            if sets.isEmpty { continue }
            out.append((workout, sets))
            if let limit, out.count >= limit { break }
        }
        return out
    }

    /// The workout still open (not finished, not skipped) from today or yesterday, for the bar and the Live Activity.
    public func openWorkout(today: String) throws -> Workout? {
        try writer.read { db in
            try Workout.filter(
                Column("ended_at") == nil && Column("skipped") == false && Column("day") >= Day.adding(-1, to: today)
            )
            .order(Column("started_at").desc).fetchOne(db)
        }
    }

    public func finishWorkout(_ id: UUID, pausedSeconds: Double = 0, now: Date = .now) throws {
        try writer.write { db in
            guard var workout = try Workout.fetchOne(db, key: id.uuidString.lowercased()) else { return }
            workout.endedAt = now
            workout.pausedSeconds = pausedSeconds > 0 ? pausedSeconds : nil
            try workout.update(db)
        }
    }

    /// The last time each exercise was done before `workout`: its sets in order, for the "Previous" column.
    public func previousSets(exerciseIDs: [String], before day: String) throws -> [String: [LoggedSet]] {
        try writer.read { db in
            var out: [String: [LoggedSet]] = [:]
            let workouts = try Workout.filter(Column("day") < day && Column("skipped") == false).order(Column("day").desc)
                .fetchAll(db)
            for id in exerciseIDs {
                for workout in workouts {
                    let sets = try LoggedSet.filter(
                        Column("workout_id") == workout.id.uuidString.lowercased() && Column("exercise_id") == id
                            && Column("discarded") == false
                    ).order(Column("position")).fetchAll(db)
                    if !sets.isEmpty {
                        out[id] = sets
                        break
                    }
                }
            }
            return out
        }
    }
}
