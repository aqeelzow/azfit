import AZModel
import Foundation

/// Caffeine taken at a time.
public struct CaffeineIntake: Sendable, Equatable {
    public var at: Date
    public var mg: Double
    public var name: String

    public init(at: Date, mg: Double, name: String = "") {
        self.at = at
        self.mg = mg
        self.name = name
    }
}

/// How much caffeine is in the body now and when it falls to a sleep-friendly level.
public struct CaffeineStatus: Sendable, Equatable {
    /// Milligrams still in the body.
    public var inBodyMg: Double
    /// When it drops under `CaffeineMath.sleepFriendlyMg`; nil when it already is.
    public var clearAt: Date?
    /// Foods with caffeine but no log time, left out of the decay.
    public var untimedFoods: Int
    /// Whether any timed intake went into it.
    public var hasTimed: Bool
    /// The timed intakes, earliest first.
    public var intakes: [CaffeineIntake] = []
    /// Names and mg of foods with caffeine but no log time.
    public var untimed: [CaffeineIntake] = []
}

extension CaffeineStatus {
    /// "About 120 mg in you now · under 50 mg by 22:40", with a note for foods that had no time. Nil with nothing to say.
    public func line(time: (Date) -> String) -> String? {
        var parts: [String] = []
        if hasTimed {
            let rounded = Int((inBodyMg / 5).rounded()) * 5
            parts.append(rounded == 0 ? "Almost none in you now" : "About \(rounded) mg in you now")
            if let clearAt { parts.append("under \(Int(CaffeineMath.sleepFriendlyMg)) mg by \(time(clearAt))") }
        }
        if untimedFoods > 0 {
            parts.append("\(untimedFoods) \(untimedFoods == 1 ? "food has" : "foods have") no time, not counted here")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
}

/// Caffeine decays by half every `halfLifeHours`: each intake leaves `mg * 0.5^(hours since / 5)`.
public enum CaffeineMath {
    public static let halfLifeHours = 5.0
    /// Under this much in the body, sleep is rarely affected.
    public static let sleepFriendlyMg = 50.0

    /// What one intake leaves `hours` later. Intakes in the future leave nothing yet.
    public static func remaining(_ mg: Double, hours: Double) -> Double {
        hours < 0 ? 0 : mg * pow(0.5, hours / halfLifeHours)
    }

    public static func inBody(_ intakes: [CaffeineIntake], at now: Date) -> Double {
        intakes.reduce(0) { $0 + remaining($1.mg, hours: now.timeIntervalSince($1.at) / 3600) }
    }

    /// The time the total falls under `sleepFriendlyMg`, or nil when it is already under.
    public static func clearTime(_ intakes: [CaffeineIntake], at now: Date) -> Date? {
        let total = inBody(intakes, at: now)
        guard total > sleepFriendlyMg else { return nil }
        return now.addingTimeInterval(halfLifeHours * log2(total / sleepFriendlyMg) * 3600)
    }

    /// Timed foods with caffeine and taken caffeine supplements. A supplement's time is when it was ticked.
    public static func status(meals: [Meal], supplements: [TakenSupplement], now: Date) -> CaffeineStatus {
        let key = Micronutrient.caffeine.rawValue
        var intakes: [CaffeineIntake] = []
        var untimed: [CaffeineIntake] = []
        for meal in meals {
            guard let mg = meal.micros?[key], mg > 0 else { continue }
            let intake = CaffeineIntake(at: meal.at, mg: mg, name: meal.displayName)
            if meal.hasTime { intakes.append(intake) } else { untimed.append(intake) }
        }
        for taken in supplements where taken.supplement.micronutrient == .caffeine {
            if let mg = SupplementMath.amount(of: .caffeine, in: taken.supplement.amount, unit: taken.supplement.unit) {
                intakes.append(CaffeineIntake(at: taken.at, mg: mg, name: taken.supplement.name))
            }
        }
        intakes.sort { $0.at < $1.at }
        return CaffeineStatus(
            inBodyMg: inBody(intakes, at: now), clearAt: clearTime(intakes, at: now), untimedFoods: untimed.count,
            hasTimed: !intakes.isEmpty, intakes: intakes, untimed: untimed)
    }

    /// Minutes between chart samples.
    public static let sampleMinutes = 10

    /// The mg in the body every `sampleMinutes` from the earlier of the first intake and 6:00 on `day` until midnight.
    /// `carryIn` is the day before's intakes: they decay into this day. Empty without any intake.
    public static func series(
        _ intakes: [CaffeineIntake], carryIn: [CaffeineIntake] = [], dayStart: Date, calendar: Calendar = .current
    ) -> [(at: Date, mg: Double)] {
        guard let end = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let all = intakes + carryIn
        guard !intakes.isEmpty || all.contains(where: { remaining($0.mg, hours: dayStart.timeIntervalSince($0.at) / 3600) > 0.5 }) else {
            return []
        }
        let morning = calendar.date(byAdding: .hour, value: 6, to: dayStart) ?? dayStart
        let start = min(morning, intakes.map(\.at).min() ?? morning)
        var out: [(at: Date, mg: Double)] = []
        var t = max(start, dayStart)
        while t <= end {
            out.append((t, inBody(all, at: t)))
            t = t.addingTimeInterval(Double(sampleMinutes) * 60)
        }
        return out
    }
}
