import AZModel
import ActivityKit
import Foundation
import Observation

/// The workout in progress, kept across screens: its clock, the exercise up next, the sets done and the rest timer.
/// It's what the bar at the bottom of the app shows once you leave the workout screen, and it drives the workout's
/// Live Activity on the Lock Screen and in the Dynamic Island. It stays until the person ends it.
@MainActor
@Observable
final class LiveWorkout {
    private(set) var workoutID: UUID?
    private(set) var sessionID: UUID?
    private(set) var sessionName = ""
    private(set) var startedAt = Date.now
    private(set) var exercise = ""
    private(set) var setsDone = 0
    private(set) var setsTotal = 0
    /// The rest timer. Changing either pushes the new state to the Live Activity.
    var restEnds: Date? { didSet { push() } }
    var restLength: TimeInterval = 150 { didSet { push() } }

    @ObservationIgnored private var activity: Activity<WorkoutActivityAttributes>?

    var isActive: Bool { workoutID != nil }

    /// Starts tracking `workout`, or picks up the Live Activity already running for it (after a relaunch).
    func begin(workout: Workout, sessionID: UUID?, sessionName: String) {
        workoutID = workout.id
        self.sessionID = sessionID
        self.sessionName = sessionName
        startedAt = workout.startedAt
        restEnds = nil
        attach()
    }

    /// The exercise up next and the sets done so far.
    func progress(exercise: String, setsDone: Int, setsTotal: Int) {
        self.exercise = exercise
        self.setsDone = setsDone
        self.setsTotal = setsTotal
        push()
    }

    /// Ends tracking and the Live Activity. The workout's own record is saved by the store, not here.
    func end() {
        let running = Activity<WorkoutActivityAttributes>.activities
        activity = nil
        workoutID = nil
        sessionID = nil
        sessionName = ""
        restEnds = nil
        Self.endAll(running)
    }

    private var state: WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            exercise: exercise, setsDone: setsDone, setsTotal: setsTotal,
            restStart: restEnds.map { $0.addingTimeInterval(-restLength) }, restEnds: restEnds)
    }

    /// Uses the Live Activity already running for this workout, ends any left over from another, and starts one if
    /// there isn't one (when the person allows Live Activities).
    private func attach() {
        let running = Activity<WorkoutActivityAttributes>.activities
        Self.endAll(running.filter { $0.attributes.startedAt != startedAt })
        activity = running.first { $0.attributes.startedAt == startedAt }
        if activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(
                attributes: WorkoutActivityAttributes(sessionName: sessionName, startedAt: startedAt),
                content: ActivityContent(state: state, staleDate: nil))
        }
        push()
    }

    private func push() {
        guard let activity else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        Self.update(activity, to: content)
    }

    /// ActivityKit's calls are safe from any thread, but its types aren't marked Sendable, so they're handed over here.
    private nonisolated static func endAll(_ activities: [Activity<WorkoutActivityAttributes>]) {
        nonisolated(unsafe) let all = activities
        Task { for activity in all { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    private nonisolated static func update(
        _ activity: Activity<WorkoutActivityAttributes>, to content: ActivityContent<WorkoutActivityAttributes.ContentState>
    ) {
        nonisolated(unsafe) let target = activity
        Task { await target.update(content) }
    }
}
