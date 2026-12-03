import AZMath
import AZModel
import AZStore
import ActivityKit
import Foundation
import Observation

/// The workout in progress, kept across screens: its clock, the exercise up next, the sets done and the rest timer.
/// It's what the bar at the bottom of the app shows once you leave the workout screen, and it drives the workout's
/// Live Activity on the Lock Screen and in the Dynamic Island. It stays until the person ends it.
/// Pausing stops the clock and the rest timer without touching the stored workout (D-043).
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
    /// Sets done and planned for each exercise, in order, and the one in progress. Empty when only totals are known.
    private(set) var exercises: [WorkoutProgress.Exercise] = []
    private(set) var currentExercise: Int?
    /// The rest timer. Changing either pushes the new state to the Live Activity.
    var restEnds: Date? { didSet { push() } }
    var restLength: TimeInterval = 150 { didSet { push() } }
    /// The clock and its pauses. Pauses are kept on this phone by workout, so they survive a relaunch.
    private(set) var clock = WorkoutClock(startedAt: .now)
    /// Asks "End this workout?" over whatever screen is open. Set by the Live Activity's X.
    var confirmingEnd = false

    /// Div's coaching so far (D-041). Kept here so it's still there after leaving the workout screen.
    var coach = WorkoutCoaching()

    /// Picks the open workout back up from the store, for a Live Activity button pressed while the app wasn't running.
    @ObservationIgnored var restore: (() -> Void)?
    @ObservationIgnored private var activity: Activity<WorkoutActivityAttributes>?
    /// The last update sent to the Live Activity. Each waits for the one before, so they land in order.
    @ObservationIgnored private var pushing: Task<Void, Never>?

    init() {
        WorkoutActivityAction.handler = { [weak self] action, id in await self?.handle(action, workoutID: id) }
    }

    var isActive: Bool { workoutID != nil }
    var isPaused: Bool { clock.isPaused }
    var pausedAt: Date? { clock.pausedAt }
    /// The date the workout clock counts up from: the start, moved later by the time spent paused.
    var clockStart: Date { clock.countsFrom }
    /// Workout time at `now`, not counting pauses.
    func elapsed(at now: Date) -> TimeInterval { clock.elapsed(at: now) }
    /// Rest left at `now`, frozen while paused. Nil when no rest is running.
    func restLeft(at now: Date) -> TimeInterval? { RestClock.left(ends: restEnds, at: now, pausedAt: clock.pausedAt) }
    /// How far into the workout and the exercise in progress.
    var workoutProgress: WorkoutProgress {
        exercises.isEmpty
            ? WorkoutProgress(setsDone: setsDone, setsTotal: setsTotal) : WorkoutProgress(exercises: exercises, current: currentExercise)
    }

    /// Starts tracking `workout`, or picks up the Live Activity already running for it (after a relaunch).
    func begin(workout: Workout, sessionID: UUID?, sessionName: String) {
        workoutID = workout.id
        self.sessionID = sessionID
        self.sessionName = sessionName
        startedAt = workout.startedAt
        clock = Self.savedClock(for: workout.id, startedAt: workout.startedAt)
        exercises = []
        currentExercise = nil
        restEnds = nil
        coach = WorkoutCoaching()
        attach()
    }

    func progress(lines: [SessionPreview.Line], logged allLogged: [LoggedSet], current: Int? = nil) {
        let logged = allLogged.filter { !$0.discarded }
        var remaining = Dictionary(grouping: logged, by: \.exerciseID).mapValues(\.count)
        let counts = lines.map { line in
            let done = min(remaining[line.exerciseID, default: 0], line.sets)
            remaining[line.exerciseID, default: 0] -= done
            return WorkoutProgress.Exercise(done: done, total: line.sets)
        }
        let selected = current ?? counts.firstIndex { $0.done < $0.total } ?? lines.indices.last
        progress(
            exercise: selected.map { lines[$0].name } ?? "", setsDone: logged.count,
            setsTotal: lines.reduce(0) { $0 + $1.sets }, exercises: counts, current: selected)
    }

    /// The same, with each exercise's sets in order, so the bar shows the exercise in progress too. `current` is the
    /// exercise up next; by default the first with sets left.
    func progress(
        exercise: String, setsDone: Int, setsTotal: Int, exercises: [WorkoutProgress.Exercise], current: Int? = nil
    ) {
        self.exercise = exercise
        self.setsDone = setsDone
        self.setsTotal = setsTotal
        self.exercises = exercises
        currentExercise = current
        push()
    }

    /// Stops the workout clock and any rest timer.
    func pause() {
        guard isActive, !clock.isPaused else { return }
        clock.pause(at: .now)
        save()
        push()
    }

    /// Restarts the clock, and the rest timer where it stopped.
    func resume() {
        guard isActive, clock.isPaused else { return }
        let paused = clock.resume(at: .now)
        save()
        if let ends = restEnds { restEnds = ends.addingTimeInterval(paused) } else { push() }
    }

    func togglePause() { isPaused ? resume() : pause() }

    /// Stops the rest timer. The workout keeps going.
    func cancelRest() { restEnds = nil }

    /// Ends tracking and the Live Activity. The workout's own record is saved by the store, not here.
    func end() {
        let running = Activity<WorkoutActivityAttributes>.activities
        activity = nil
        workoutID = nil
        sessionID = nil
        sessionName = ""
        restEnds = nil
        exercises = []
        currentExercise = nil
        clock = WorkoutClock(startedAt: .now)
        confirmingEnd = false
        coach = WorkoutCoaching()
        Self.forgetPauses()
        Self.endAll(running)
    }

    /// A Live Activity button. When the app was launched for it, the workout is picked up from the store first.
    private func handle(_ action: WorkoutActivityAction, workoutID id: UUID?) async {
        if !isActive { restore?() }
        guard isActive, id == nil || id == workoutID else { return }
        switch action {
        case .pause: pause()
        case .resume: resume()
        case .cancelRest: cancelRest()
        }
        await pushing?.value
    }

    private var state: WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            exercise: exercise, setsDone: setsDone, setsTotal: setsTotal,
            restStart: restEnds.map { $0.addingTimeInterval(-restLength) }, restEnds: restEnds, workoutID: workoutID,
            exerciseDone: exercises.isEmpty ? nil : exercises.map(\.done),
            exerciseTotals: exercises.isEmpty ? nil : exercises.map(\.total), currentExercise: currentExercise,
            pausedTotal: clock.pausedTotal, pausedAt: clock.pausedAt)
    }

    /// The rest's end, while one runs: the system redraws the activity then, so it never shows a finished rest.
    private var staleDate: Date? {
        guard !clock.isPaused, let restEnds, restEnds > .now else { return nil }
        return restEnds
    }

    /// Uses the Live Activity already running for this workout, ends any left over from another, and starts one if
    /// there isn't one (when the person allows Live Activities). A rest still running on it carries on.
    private func attach() {
        let running = Activity<WorkoutActivityAttributes>.activities
        Self.endAll(running.filter { $0.attributes.startedAt != startedAt })
        activity = running.first { $0.attributes.startedAt == startedAt }
        if let shown = activity?.content.state, let ends = shown.restEnds,
            RestClock.left(ends: ends, at: .now, pausedAt: clock.pausedAt) != nil
        {
            if let start = shown.restStart { restLength = ends.timeIntervalSince(start) }
            restEnds = ends
        }
        if activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(
                attributes: WorkoutActivityAttributes(sessionName: sessionName, startedAt: startedAt),
                content: ActivityContent(state: state, staleDate: staleDate))
        }
        push()
    }

    private func push() {
        guard let activity else { return }
        pushing = Self.update(activity, to: ActivityContent(state: state, staleDate: staleDate), after: pushing)
    }

    // MARK: Pauses on this phone

    private static let pauseKey = "LiveWorkout.pauses."

    private static func savedClock(for id: UUID, startedAt: Date) -> WorkoutClock {
        guard let data = UserDefaults.standard.data(forKey: pauseKey + id.uuidString),
            var clock = try? JSONDecoder().decode(WorkoutClock.self, from: data)
        else { return WorkoutClock(startedAt: startedAt) }
        clock.startedAt = startedAt
        return clock
    }

    private func save() {
        guard let workoutID, let data = try? JSONEncoder().encode(clock) else { return }
        UserDefaults.standard.set(data, forKey: Self.pauseKey + workoutID.uuidString)
    }

    /// Clears every workout's pauses, including any left by a workout that never ended here.
    private static func forgetPauses() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(pauseKey) { defaults.removeObject(forKey: key) }
    }

    // MARK: ActivityKit

    /// ActivityKit's calls are safe from any thread, but its types aren't marked Sendable, so they're handed over here.
    private nonisolated static func endAll(_ activities: [Activity<WorkoutActivityAttributes>]) {
        nonisolated(unsafe) let all = activities
        Task { for activity in all { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    private nonisolated static func update(
        _ activity: Activity<WorkoutActivityAttributes>, to content: ActivityContent<WorkoutActivityAttributes.ContentState>,
        after previous: Task<Void, Never>?
    ) -> Task<Void, Never> {
        nonisolated(unsafe) let target = activity
        return Task {
            await previous?.value
            await target.update(content)
        }
    }
}

/// What Div's coaching remembers during a workout, by exercise ID. Nothing here reaches the plan.
struct WorkoutCoaching {
    /// Div's card on the workout screen.
    struct Card: Equatable, Identifiable {
        let id = UUID()
        var exerciseID: String
        var advice: SetCoach.Advice
        var question: SetCoach.Question?
        /// How to take back the answer this card shows, for as long as the card stands.
        var undo: Undo?
        var text: String { question?.text ?? advice.message }
    }

    /// What an answer changed, and the question it answered.
    struct Undo: Equatable {
        var advice: SetCoach.Advice
        var question: SetCoach.Question
        var decided: Decided?
        /// The set whose effort the answer set, with what it was before.
        var set: Effort?
        /// The answer added a minute of rest.
        var extendedRest = false

        struct Effort: Equatable {
            var id: UUID
            var rir: Double?
            var notGiven: Bool
        }
    }

    /// The next set after an answer or an approved change, for as long as `setsDone` is still true.
    struct Decided: Equatable {
        var setsDone: Int
        var advice: SetCoach.Advice
    }

    var card: Card?
    var decided: [String: Decided] = [:]
    /// Questions already asked.
    var asked: [String: Set<SetCoach.Question.Kind>] = [:]
    /// Sets logged with the picker left where it starts, so their effort is the picker's, not the person's.
    var effortNotGiven: Set<UUID> = []
    /// Exercises whose first weight was Div's guess.
    var guessed: Set<String> = []
    /// A question to Div typed but not sent.
    var draft = ""
}
