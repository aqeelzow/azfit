import AZModel
import Foundation

/// How long a finished workout took, for its row on the session screen.
public enum WorkoutLength {
    /// Seconds from start to finish, less time paused. Nil while the workout is still open.
    public static func seconds(_ workout: Workout) -> TimeInterval? {
        guard let end = workout.endedAt else { return nil }
        return max(0, end.timeIntervalSince(workout.startedAt) - (workout.pausedSeconds ?? 0))
    }

    /// "52 Min", "1 h 4 Min", "2 h". Under a minute shows "1 Min".
    public static func label(seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes) Min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) Min"
    }

    /// The length of a finished workout, or nil while it's in progress.
    public static func label(_ workout: Workout) -> String? {
        seconds(workout).map { label(seconds: $0) }
    }
}
