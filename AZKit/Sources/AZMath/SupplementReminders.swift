import AZModel
import Foundation

/// One repeating weekly reminder: a weekday (as `Calendar`: 1 is Sunday), an hour and a minute.
public struct ReminderTrigger: Sendable, Equatable, Hashable {
    /// "supplement.<id>.<weekday>", with the weekday as the app numbers it (1 is Monday), so it stays stable.
    public var identifier: String
    /// `Calendar`'s numbering: 1 is Sunday ... 7 is Saturday.
    public var weekday: Int
    public var hour: Int
    public var minute: Int
}

/// When a supplement's local notifications fire.
public enum SupplementReminders {
    public static let identifierPrefix = "supplement."

    /// The weekday as `Calendar` numbers it, from the app's (1 is Monday ... 7 is Sunday).
    public static func calendarWeekday(_ appWeekday: Int) -> Int { appWeekday % 7 + 1 }

    public static func identifier(for supplement: Supplement, weekday: Int) -> String {
        "\(identifierPrefix)\(supplement.id.uuidString.lowercased()).\(weekday)"
    }

    /// One trigger per weekday it is taken. None when it has no reminder time (or a bad one) or was removed.
    public static func triggers(for supplement: Supplement) -> [ReminderTrigger] {
        guard !supplement.removed, let minute = supplement.remindMinute, (0..<1440).contains(minute) else { return [] }
        return supplement.weekdays.filter { (1...7).contains($0) }.map {
            ReminderTrigger(
                identifier: identifier(for: supplement, weekday: $0), weekday: calendarWeekday($0), hour: minute / 60, minute: minute % 60)
        }
    }

    /// Minutes after midnight for an hour and minute.
    public static func minutes(hour: Int, minute: Int) -> Int { hour * 60 + minute }

    /// The notification's title and body.
    public static func content(for supplement: Supplement) -> (title: String, body: String) {
        ("Time for \(supplement.name)", supplement.amountText)
    }
}
