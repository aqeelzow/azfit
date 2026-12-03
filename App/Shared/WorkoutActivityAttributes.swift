import ActivityKit
import Foundation

/// The workout's Live Activity: the clock and the rest timer, on the Lock Screen and in the Dynamic Island. Shared by
/// the app, which starts and updates it, and the widget, which draws it. Clocks are drawn by the system from dates, so
/// they keep counting while the app is in the background.
nonisolated struct WorkoutActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        /// The exercise up next, and the sets done out of all the session's sets.
        var exercise: String
        var setsDone: Int
        var setsTotal: Int
        /// The rest timer, when one is running: from `restStart` until `restEnds`.
        var restStart: Date?
        var restEnds: Date?
    }

    var sessionName: String
    var startedAt: Date
}
