import ActivityKit
import AppIntents
import Foundation

/// The buttons on the workout's Live Activity. Live Activity intents run in the app's process, which iOS launches in
/// the background if it isn't running, so the app's `LiveWorkout` does the work through `handler` (D-043).
enum WorkoutActivityAction: Sendable {
    case pause
    case resume
    case cancelRest

    /// Set by `LiveWorkout` when it's created. Nil in the widget, which only draws.
    static var handler: ((WorkoutActivityAction, UUID?) async -> Void)?

    static func run(_ action: WorkoutActivityAction, workoutID: String) async {
        // Redraw the activity first, so the button answers instantly; the app then saves and sends the full state.
        await showAtOnce(action, workoutID: UUID(uuidString: workoutID))
        // The app creates its `LiveWorkout` (which sets the handler) as it launches; wait a moment if the button won the race.
        var waited = 0
        while handler == nil, waited < 40 {
            try? await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        await handler?(action, UUID(uuidString: workoutID))
    }

    /// What the button does, applied straight to the running activity without waiting for the app to load the workout.
    private static func showAtOnce(_ action: WorkoutActivityAction, workoutID: UUID?) async {
        let now = Date.now
        for activity in Activity<WorkoutActivityAttributes>.activities {
            var state = activity.content.state
            guard workoutID == nil || state.workoutID == nil || state.workoutID == workoutID else { continue }
            switch action {
            case .cancelRest:
                state.restStart = nil
                state.restEnds = nil
            case .pause:
                guard state.pausedAt == nil else { continue }
                state.pausedAt = now
            case .resume:
                guard let pausedAt = state.pausedAt else { continue }
                let paused = now.timeIntervalSince(pausedAt)
                state.pausedTotal = (state.pausedTotal ?? 0) + paused
                state.pausedAt = nil
                state.restStart = state.restStart?.addingTimeInterval(paused)
                state.restEnds = state.restEnds?.addingTimeInterval(paused)
            }
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }
}

/// Pauses or resumes the workout clock, and the rest timer with it.
struct PauseWorkoutIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Workout"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutID: String
    @Parameter(title: "Pause") var pause: Bool

    init() {}

    init(workoutID: UUID?, pause: Bool) {
        self.workoutID = workoutID?.uuidString ?? ""
        self.pause = pause
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await WorkoutActivityAction.run(pause ? .pause : .resume, workoutID: workoutID)
        return .result()
    }
}

/// Stops the rest timer. The workout keeps going.
struct CancelRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cancel Rest Timer"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutID: String

    init() {}

    init(workoutID: UUID?) {
        self.workoutID = workoutID?.uuidString ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await WorkoutActivityAction.run(.cancelRest, workoutID: workoutID)
        return .result()
    }
}

/// The link the Live Activity's X opens when no rest is running: the app asks "End this workout?".
nonisolated enum WorkoutLink {
    static let endWorkout = URL(string: "azfit://workout/end")!

    static func isEndWorkout(_ url: URL) -> Bool {
        url.scheme == endWorkout.scheme && url.host() == endWorkout.host() && url.path() == endWorkout.path()
    }
}
