import Foundation

/// The workout clock with pauses (D-043). The stored workout keeps its real start; pausing only moves the date the
/// clock counts from, so the system can draw it from dates while the app isn't running.
public struct WorkoutClock: Sendable, Equatable, Codable {
    public var startedAt: Date
    /// Time spent paused before the current pause.
    public var pausedTotal: TimeInterval
    /// When the current pause began. Nil while the clock runs.
    public var pausedAt: Date?

    public init(startedAt: Date, pausedTotal: TimeInterval = 0, pausedAt: Date? = nil) {
        self.startedAt = startedAt
        self.pausedTotal = max(0, pausedTotal)
        self.pausedAt = pausedAt
    }

    public var isPaused: Bool { pausedAt != nil }

    /// The start of a clock that never paused and shows the same time: what the system counts up from.
    public var countsFrom: Date { startedAt.addingTimeInterval(pausedTotal) }

    /// Workout time at `now`, not counting pauses. Frozen while paused.
    public func elapsed(at now: Date) -> TimeInterval {
        max(0, (pausedAt ?? now).timeIntervalSince(countsFrom))
    }

    /// Stops the clock. Pausing a paused clock does nothing.
    public mutating func pause(at now: Date) {
        guard pausedAt == nil else { return }
        pausedAt = max(now, startedAt)
    }

    /// Restarts the clock and returns how long it was paused, so a rest timer can move by the same amount.
    @discardableResult
    public mutating func resume(at now: Date) -> TimeInterval {
        guard let pausedAt else { return 0 }
        let span = max(0, now.timeIntervalSince(pausedAt))
        pausedTotal += span
        self.pausedAt = nil
        return span
    }
}

/// The rest timer between sets, which pauses with the workout.
public enum RestClock {
    /// Seconds left at `now`, or nil when there's no rest running. Frozen at `pausedAt` while paused.
    public static func left(ends: Date?, at now: Date, pausedAt: Date? = nil) -> TimeInterval? {
        guard let ends else { return nil }
        let left = ends.timeIntervalSince(pausedAt ?? now)
        return left > 0 ? left : nil
    }

    /// How much of the rest is left, from 1 (just started) to 0 (over).
    public static func fractionLeft(ends: Date, length: TimeInterval, at now: Date, pausedAt: Date? = nil) -> Double {
        guard length > 0, let left = left(ends: ends, at: now, pausedAt: pausedAt) else { return 0 }
        return min(1, left / length)
    }
}

/// How far into the workout and the current exercise, for the progress bar split into one segment per exercise.
public struct WorkoutProgress: Sendable, Equatable {
    public struct Exercise: Sendable, Equatable, Codable {
        public var done: Int
        public var total: Int
        public init(done: Int, total: Int) {
            self.done = max(0, done)
            self.total = max(0, total)
        }
    }

    /// One exercise's part of the bar. `width` is its share of the bar, `filled` how much of it is done.
    public struct Segment: Sendable, Equatable {
        public var width: Double
        public var filled: Double
        public var isCurrent: Bool
    }

    public var exercises: [Exercise]
    /// The exercise in progress: the one given, or else the first with sets left.
    public var current: Int?

    public init(exercises: [Exercise], current: Int? = nil) {
        self.exercises = exercises.filter { $0.total > 0 }
        if let current, exercises.indices.contains(current), exercises[current].total > 0 {
            // Indices move when empty exercises are dropped.
            self.current = exercises[..<current].filter { $0.total > 0 }.count
        } else {
            self.current = self.exercises.firstIndex { $0.done < $0.total }
        }
    }

    /// Only the totals, when the exercises aren't known: one segment.
    public init(setsDone: Int, setsTotal: Int) {
        self.init(exercises: setsTotal > 0 ? [Exercise(done: setsDone, total: setsTotal)] : [])
    }

    public var setsDone: Int { exercises.reduce(0) { $0 + min($1.done, $1.total) } }
    public var setsTotal: Int { exercises.reduce(0) { $0 + $1.total } }
    public var fraction: Double { setsTotal == 0 ? 0 : Double(setsDone) / Double(setsTotal) }
    public var isFinished: Bool { setsTotal > 0 && setsDone >= setsTotal }

    /// The set up next in the current exercise, and how many it has: (3, 4) is "Set 3 of 4".
    public var nextSet: (number: Int, of: Int)? {
        guard let current else { return nil }
        let exercise = exercises[current]
        return (min(exercise.done + 1, exercise.total), exercise.total)
    }

    /// Segment widths follow each exercise's sets, so the whole bar reads as sets done. A small floor keeps a
    /// one-set exercise visible.
    public func segments(minimumWidth: Double = 0.06) -> [Segment] {
        guard setsTotal > 0 else { return [] }
        let raw = exercises.map { max(Double($0.total) / Double(setsTotal), minimumWidth) }
        let sum = raw.reduce(0, +)
        return exercises.enumerated().map { index, exercise in
            Segment(
                width: raw[index] / sum, filled: Double(min(exercise.done, exercise.total)) / Double(exercise.total),
                isCurrent: index == current)
        }
    }
}

/// Title Case for names shown on the Lock Screen: "Lat pulldown" is "Lat Pulldown". A word that already has a capital
/// ("RDL", "EZ-bar") is left as written, and short joining words stay lowercase unless they come first or last.
public enum TitleCase {
    static let minor: Set<String> = [
        "a", "an", "and", "as", "at", "but", "by", "for", "in", "nor", "of", "on", "or", "per", "the", "to", "vs", "via", "with", "x",
    ]

    public static func apply(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        let last = words.lastIndex { !$0.isEmpty }
        let first = words.firstIndex { !$0.isEmpty }
        return words.enumerated().map { index, word -> String in
            let word = String(word)
            if word.contains(where: \.isUppercase) { return word }
            if minor.contains(word), index != first, index != last { return word }
            return capitalizeParts(word)
        }
        .joined(separator: " ")
    }

    /// Capitalizes the first letter of each part split by "-" or "/": "single-leg" is "Single-Leg".
    private static func capitalizeParts(_ word: String) -> String {
        var result = ""
        var atStart = true
        for character in word {
            if atStart, character.isLetter {
                result += character.uppercased()
                atStart = false
            } else {
                result.append(character)
                if character == "-" || character == "/" {
                    atStart = true
                } else if character.isLetter || character.isNumber {
                    atStart = false
                }
            }
        }
        return result
    }
}
