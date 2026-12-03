import ActivityKit
import Foundation

/// The workout's Live Activity: the clock and the rest timer, on the Lock Screen and in the Dynamic Island. Shared by
/// the app, which starts and updates it, and the widget, which draws it. Clocks are drawn by the system from dates, so
/// they keep counting while the app is in the background.
nonisolated struct WorkoutActivityAttributes: ActivityAttributes {
    /// Fields added after the first version are optional, so an activity started by an older build still decodes.
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        /// The exercise up next, and the sets done out of all the session's sets.
        var exercise: String
        var setsDone: Int
        var setsTotal: Int
        /// The rest timer, when one is running: from `restStart` until `restEnds`.
        var restStart: Date?
        var restEnds: Date?
        /// The workout, so a button on an old activity can't act on a newer workout.
        var workoutID: UUID?
        /// Sets done and planned for each exercise, in order, and the one in progress (D-043).
        var exerciseDone: [Int]?
        var exerciseTotals: [Int]?
        var currentExercise: Int?
        /// The workout clock counts from `startedAt` plus `pausedTotal`, and stands still from `pausedAt`.
        var pausedTotal: TimeInterval?
        var pausedAt: Date?
    }

    var sessionName: String
    var startedAt: Date
}

nonisolated extension WorkoutActivityAttributes.ContentState {
    var isPaused: Bool { pausedAt != nil }

    /// The date the workout clock counts up from.
    func clockStart(_ startedAt: Date) -> Date { startedAt.addingTimeInterval(pausedTotal ?? 0) }
}
