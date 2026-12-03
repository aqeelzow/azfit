import AZModel
import AZStore
import AZSync
import Foundation
import Observation
import UIKit
import UserNotifications

/// App-wide dependencies, injected through the SwiftUI environment with `.environment(_:)`.
/// Views read it with `@Environment(AppEnvironment.self)` instead of creating things themselves.
@MainActor
@Observable
final class AppEnvironment {
    /// This person's database: everything they log, the plan, and Div's changes (D-005).
    let store: AZStore
    /// The Mac running AZfit Bridge, where Div runs. Syncs `store` with it.
    let bridge: BridgeConnection
    /// The conversation on the Div screen. Kept here so it survives leaving the screen.
    let chat: ChatSession
    /// Body weight from Apple Health, once the person connects it.
    let health = HealthWeights()
    /// The workout in progress, across screens and in its Live Activity.
    let live = LiveWorkout()
    /// Food search and barcode lookup (Open Food Facts).
    let foods = FoodDatabase()
    /// Who this is. Nil until onboarding saves them.
    private(set) var profile: Profile?
    /// Bumped after every write, so screens reading the store refresh.
    private(set) var revision = 0
    /// Workouts Div is reviewing right now.
    private(set) var reviewing: Set<UUID> = []
    /// Why the last review couldn't run, for the screen.
    private(set) var reviewProblem: String?
    /// Tried this launch, so a failing review doesn't keep spending the person's Claude usage.
    @ObservationIgnored private var attempted: Set<UUID> = []

    init(store: AZStore, bridge: BridgeConnection) {
        self.store = store
        self.bridge = bridge
        bridge.store = store
        chat = ChatSession(bridge: bridge)
        try? store.fillMissingTarget(today: Day.string(.now))
        profile = try? store.profile()
        chat.onChange = { [weak self] in self?.changed() }
        // Asked the first time Div is messaged, when the reason is obvious.
        chat.onSend = { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
        chat.onReply = { [weak self] reply in self?.notifyIfAway(title: "Div", body: reply) }
    }

    // MARK: Leaving the app

    @ObservationIgnored private var backgroundTime = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var backgroundWait: Task<Void, Never>?

    func becameActive() {
        endBackgroundTime()
        bridge.connect()
        syncHealth()
        restoreLiveWorkout()
    }

    /// Picks up a workout still open from today or yesterday (the app was closed mid-workout), so its bar and Live
    /// Activity come back. Nothing open means nothing tracked.
    func restoreLiveWorkout() {
        guard !live.isActive else { return }
        guard let open = try? store.openWorkout(today: today) else { return }
        let plan = (try? store.weekSessions(today: today))?.first { $0.session.id == open.plannedSessionID }
        let sets = (try? store.sets(in: open.id)) ?? []
        let next = plan?.lines.first { line in sets.filter { $0.exerciseID == line.exerciseID }.count < line.sets }
        live.begin(workout: open, sessionID: plan?.session.id, sessionName: plan?.session.name ?? open.name)
        live.progress(
            exercise: next?.name ?? "", setsDone: sets.count, setsTotal: plan?.lines.reduce(0) { $0 + $1.sets } ?? 0)
    }

    /// Finishes the workout in progress (what was logged is kept) and stops its timers.
    func endLiveWorkout() {
        if let id = live.workoutID {
            try? store.finishWorkout(id)
            changed()
            reviewFinishedWorkouts()
        }
        live.end()
    }

    /// Leaving the app closes the connection, unless Div is mid-answer: then iOS is asked for more time (about half a
    /// minute) to receive it, with a notification when it lands. A slower answer waits on the Mac and is collected
    /// when the app is opened again.
    func enteredBackground() {
        guard bridge.isAnswering else { return bridge.stop() }
        endBackgroundTime()
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Div is answering") { [weak self] in
            self?.ranOutOfBackgroundTime()
        }
        backgroundWait = Task { [weak self] in
            while self?.bridge.isAnswering == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
            // A moment for Div's changes to sync back.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.bridge.stop()
            self?.endBackgroundTime()
        }
    }

    private func ranOutOfBackgroundTime() {
        if bridge.isAnswering { notifyIfAway(title: "Div is still working on it", body: "Open AZfit to get the answer.") }
        bridge.stop()
        endBackgroundTime()
    }

    private func endBackgroundTime() {
        backgroundWait?.cancel()
        backgroundWait = nil
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    private func notifyIfAway(title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    /// Call after writing to the store: screens refresh, and the Mac gets the new rows.
    func changed() {
        profile = try? store.profile()
        revision += 1
        Task { try? await bridge.sync() }
    }

    /// Reads new weigh-ins from Apple Health, when connected, and refreshes the screens if any came in.
    func syncHealth(allHistory: Bool = false) {
        Task {
            if await health.sync(into: store, allHistory: allHistory) > 0 { changed() }
        }
    }

    /// Connects Apple Health for weight and reads it in.
    func connectHealth() {
        Task {
            await health.connect(into: store)
            changed()
        }
    }

    /// Asks Div to review finished workouts from the last two days that don't have a note yet. Runs after Finish and
    /// whenever the Mac comes back; each workout is tried once per launch.
    func reviewFinishedWorkouts() {
        guard bridge.isReady else { return }
        let since = Day.adding(-2, to: Day.string(.now))
        let pending = ((try? store.workoutsAwaitingReview(since: since)) ?? []).filter { !attempted.contains($0.id) }
        for workout in pending {
            attempted.insert(workout.id)
            reviewing.insert(workout.id)
            Task {
                defer {
                    reviewing.remove(workout.id)
                    revision += 1
                }
                do {
                    if case .failed(let reason) = try await bridge.ask(.sessionReview(SessionReviewRequest(workoutID: workout.id))) {
                        reviewProblem = reason
                    } else {
                        reviewProblem = nil
                    }
                    try await bridge.sync()
                    profile = try? store.profile()
                } catch {
                    reviewProblem = "\(error)"
                }
            }
        }
    }

    /// Saves who they are, their targets and a template plan (D-028).
    func finishOnboarding(_ profile: Profile, weightKg: Double?, weekdays: Set<Int>) {
        do {
            try store.start(profile, weightKg: weightKg, today: Day.string(.now), weekdays: weekdays)
        } catch {
            assertionFailure("Couldn't save onboarding: \(error)")
        }
        changed()
    }

    static func live() -> AppEnvironment {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let store: AZStore
        do {
            store = try AZStore(url: support.appending(path: "AZfit/azfit.sqlite"))
        } catch {
            fatalError("Couldn't open the database: \(error)")
        }
        return AppEnvironment(store: store, bridge: BridgeConnection(storage: KeychainPairingStorage(), phoneName: UIDevice.current.name))
    }

    /// An in-memory person with a 4-day plan, for previews.
    static func preview() -> AppEnvironment {
        let store = try! AZStore.inMemory()
        try? store.start(
            Profile(name: "Alex", sex: .male, birthYear: 1997, heightCm: 180, goal: .cut, trainingDays: 4), weightKg: 84,
            today: Day.string(.now))
        return AppEnvironment(store: store, bridge: BridgeConnection(storage: MemoryPairingStorage(), phoneName: "iPhone"))
    }
}
