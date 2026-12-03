import AZModel
import AZStore
import Foundation

/// Screen helpers: today's date and the person's units, read so views refresh when the store changes.
extension AppEnvironment {
    var today: String {
        _ = revision
        return Day.string(.now)
    }

    /// The day food is logged to: the one Eat is showing (a past day), otherwise today.
    var logDay: String { eatDay ?? today }

    /// When a food is logged to `logDay`: now on today, otherwise the same time of day on that day.
    func logTime(_ time: Date = .now) -> Date {
        guard let eatDay, let date = Day.date(eatDay) else { return time }
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: time)
        return Calendar.current.date(bySettingHour: c.hour ?? 12, minute: c.minute ?? 0, second: c.second ?? 0, of: date) ?? date
    }

    /// "Log Food Times" in Settings (What Div knows): on by default. It decides whether a new food keeps a time.
    static let logFoodTimesKey = "logFoodTimes"

    static var logsFoodTimes: Bool {
        UserDefaults.standard.object(forKey: logFoodTimesKey) as? Bool ?? true
    }

    /// The one way a new food is logged (search, barcode, typed, photo, voice, quick add, Log Again), so the setting applies
    /// to all of them.
    func logMeal(_ meal: Meal) throws {
        try store.logMeal(meal, hasTime: Self.logsFoodTimes)
    }

    var units: UnitSystem { profile?.units ?? .canadian }

    /// Div's latest Sunday review, while it's still this week's news (8 days).
    var recentWeekReview: WeekReview? {
        guard let review = try? store.latestWeekReview(), review.weekEnding >= Day.adding(-8, to: today) else { return nil }
        return review
    }

    /// "Wednesday, Nov 25"
    static func caption(_ day: String) -> String {
        Day.date(day)?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) ?? day
    }

    /// "Morning, Sam", or just "Morning".
    var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let part = hour < 12 ? "Morning" : hour < 18 ? "Afternoon" : "Evening"
        return profile?.name.flatMap { $0.isEmpty ? nil : "\(part), \($0)" } ?? part
    }
}

extension WeekStrip {
    init(_ week: [WeekDay], selected: String? = nil, onTap: ((WeekDay) -> Void)? = nil) {
        let letters = ["M", "T", "W", "T", "F", "S", "S"]
        self.init(
            days: week.enumerated().map { index, day in
                let state: Day =
                    switch day.state {
                    case .done: .done
                    case .open: .open
                    case .missed: .missed
                    case .today: .today
                    case .movedByDiv: .movedByDiv
                    }
                return (letters[index % 7], day.date, state)
            },
            sessions: week.map(\.sessionName),
            selected: week.firstIndex { $0.day == selected },
            onTap: onTap.map { tap in { index in if week.indices.contains(index) { tap(week[index]) } } })
    }
}

extension Int {
    /// "1,110"
    var grouped: String { formatted(.number.grouping(.automatic)) }
}
