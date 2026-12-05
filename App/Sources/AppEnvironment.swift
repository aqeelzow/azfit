import AZMath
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
    /// The day the Eat screen is showing, when it isn't today. Nil: today. Food logged from Eat goes to this day.
    var eatDay: String?
    /// Where logging out stands, for the logout screen.
    private(set) var logOut: LogOutState = .idle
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
        // Rows from the Mac (or a supplement edited on another phone) can change the reminders.
        bridge.onPulled = { [weak self] in
            self?.revision += 1
            self?.rescheduleSupplementReminders()
        }
        rescheduleSupplementReminders()
        // Asked the first time Div is messaged, when the reason is obvious.
        chat.onSend = { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
        chat.onReply = { [weak self] reply in self?.notifyIfAway(title: "Div", body: reply) }
        // A Live Activity button pressed while the app wasn't running picks the workout up first (D-043).
        live.restore = { [weak self] in self?.restoreLiveWorkout() }
    }

    // MARK: Leaving the app

    @ObservationIgnored private var backgroundTime = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var backgroundWait: Task<Void, Never>?

    func becameActive() {
        endBackgroundTime()
        bridge.connect()
        syncHealth()
        restoreLiveWorkout()
        WidgetSync.update(self)
    }

    /// Picks up a workout still open from today or yesterday (the app was closed mid-workout), so its bar and Live
    /// Activity come back. Nothing open means nothing tracked.
    func restoreLiveWorkout() {
        guard !live.isActive else { return }
        guard let open = try? store.openWorkout(today: today) else { return }
        let plan = (try? store.weekSessions(today: today))?.first { $0.session.id == open.plannedSessionID }
        let sets = (try? store.sets(in: open.id)) ?? []
        let lines = plan?.lines(with: sets)
        live.begin(workout: open, sessionID: plan?.session.id, sessionName: plan?.session.name ?? open.name)
        live.progress(lines: lines ?? [], logged: sets)
    }

    /// Finishes the workout in progress (what was logged is kept) and stops its timers.
    func endLiveWorkout() {
        if let id = live.workoutID {
            try? store.finishWorkout(id, pausedSeconds: live.clock.pausedTime(at: .now))
            changed()
            reviewFinishedWorkouts()
        }
        live.end()
    }

    /// Leaving the app keeps the connection for about 30 seconds (a quick switch back finds it still up), then closes
    /// it. If Div is mid-answer it stays until the answer lands: iOS is asked for more time (about half a minute), with a notification when it lands. A slower answer waits on the Mac and is collected
    /// when the app is opened again.
    func enteredBackground() {
        WidgetSync.update(self)
        endBackgroundTime()
        let wasAnswering = bridge.isAnswering
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Div is answering") { [weak self] in
            self?.ranOutOfBackgroundTime()
        }
        backgroundWait = Task { [weak self] in
            if !wasAnswering { try? await Task.sleep(for: .seconds(30)) }
            while self?.bridge.isAnswering == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
            // A moment for Div's changes to sync back.
            if wasAnswering { try? await Task.sleep(for: .seconds(2)) }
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
        WidgetSync.update(self)
        rescheduleSupplementReminders()
        Task { try? await bridge.sync() }
    }

    /// Makes the pending supplement notifications match the supplements: one repeating weekly notification per weekday
    /// of each supplement with a reminder time. Only what differs is removed or added. It doesn't skip a supplement
    /// already ticked today (repeating triggers can't know).
    func rescheduleSupplementReminders() {
        let wanted: [(trigger: ReminderTrigger, supplement: Supplement)] = ((try? store.supplements()) ?? []).flatMap { s in
            SupplementReminders.triggers(for: s).map { ($0, s) }
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let ours = pending.filter { $0.identifier.hasPrefix(SupplementReminders.identifierPrefix) }
            let wantedIDs = Set(wanted.map(\.trigger.identifier))
            center.removePendingNotificationRequests(withIdentifiers: ours.map(\.identifier).filter { !wantedIDs.contains($0) })
            for (trigger, supplement) in wanted {
                let text = SupplementReminders.content(for: supplement)
                var parts = DateComponents()
                parts.weekday = trigger.weekday
                parts.hour = trigger.hour
                parts.minute = trigger.minute
                if let existing = ours.first(where: { $0.identifier == trigger.identifier }),
                    let calendar = existing.trigger as? UNCalendarNotificationTrigger,
                    calendar.dateComponents == parts, existing.content.title == text.title, existing.content.body == text.body
                {
                    continue
                }
                let content = UNMutableNotificationContent()
                content.title = text.title
                content.body = text.body
                content.sound = .default
                let request = UNNotificationRequest(
                    identifier: trigger.identifier, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: true))
                try? await center.add(request)
            }
        }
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

    // MARK: Logging out

    /// Where logging out stands. `prepareLogOut` backs up to the Mac; `finishLogOut` clears this phone.
    enum LogOutState: Equatable {
        case idle
        case backingUp
        /// Backed up, and the Mac holds everything that was here.
        case ready(LogOutSummary)
        /// The backup isn't complete. Nothing is cleared unless the person explicitly discards what isn't on the Mac.
        case failed(LogOutSummary)
        case wiping
    }

    struct LogOutSummary: Equatable {
        /// The newest local sequence the backup covered. Anything written after it makes the backup stale.
        var newestSeq: Int64
        /// Changes that haven't reached the Mac, plus custom foods it was skipped over.
        var unsent: Int
        var customFoods: Int
        var bodyScans: Int
        /// Why the backup isn't complete, for the screen. Nil when it is.
        var problem: String?
    }

    enum LogOutError: Error, CustomStringConvertible {
        case notBackedUp
        case backupIncomplete(String)
        case refused(String)

        var description: String {
            switch self {
            case .notBackedUp: "Back up to your Mac before logging out."
            case .backupIncomplete(let reason), .refused(let reason): reason
            }
        }
    }

    /// Settings that belong to whoever is using this phone, cleared on logout so the next person starts clean.
    private static let personalDefaults = ["scanIntroSeen", "scanVoice", FoodScanView.plateDiameterKey, AppEnvironment.logFoodTimesKey]

    /// Phase one: backs up everything to the paired Mac and checks that the Mac holds it. Sending drains what's pending;
    /// the backup is only complete when this phone's persisted acknowledgement reaches its newest sequence. Clears nothing.
    func prepareLogOut() async {
        guard logOut != .backingUp, logOut != .wiping else { return }
        logOut = .backingUp
        var problem: String?
        do {
            try await bridge.backupForLogout()
        } catch {
            problem = error.localizedDescription
        }
        let summary: LogOutSummary
        do {
            let status = try store.logOutStatus(for: BridgeConnection.bridgePeer)
            if problem == nil, status.acknowledgedSeq < status.newestSeq || status.unsent > 0 {
                problem = LogOutProblem.unsaved(status.unsent).description
            }
            summary = LogOutSummary(
                newestSeq: status.newestSeq, unsent: status.unsent, customFoods: status.customFoods,
                bodyScans: ScanStore.shared.scans.count, problem: problem)
        } catch {
            summary = LogOutSummary(newestSeq: 0, unsent: 0, customFoods: 0, bodyScans: 0, problem: "\(error)")
        }
        logOut = summary.problem == nil ? .ready(summary) : .failed(summary)
    }

    /// Phase two: clears this phone. Needs a complete backup, or `losingUnsaved` (the person chose to discard what isn't
    /// on the Mac). The wipe rechecks, in its own transaction, that nothing was written after the backup. Nothing is
    /// sent to the Mac: the Mac keeps its copy, and nothing is logged for sync. Scans and settings go only after the
    /// database is cleared, and the pairing is forgotten last. A failure before that puts everything back.
    func finishLogOut(losingUnsaved: Bool) async throws {
        let summary: LogOutSummary
        switch logOut {
        case .ready(let ready): summary = ready
        case .failed(let failed): summary = failed
        case .idle, .backingUp, .wiping: throw LogOutError.notBackedUp
        }
        if let problem = summary.problem, !losingUnsaved { throw LogOutError.backupIncomplete(problem) }

        logOut = .wiping
        bridge.setSyncPaused(true)
        bridge.stop()
        live.end()
        let staged: URL
        do {
            staged = try LogOutScans.stage()
        } catch {
            resumeAfterFailedLogOut(summary)
            throw LogOutError.refused("Couldn't set aside your body scans, so nothing was cleared: \(error.localizedDescription)")
        }
        do {
            try store.wipeAccountData(
                WipeCheck(newestSeq: summary.newestSeq, discardingUnsaved: losingUnsaved, peer: BridgeConnection.bridgePeer))
        } catch {
            // Nothing was cleared. Put the scans back; if that fails they stay in the set-aside folder, still on this phone.
            try? LogOutScans.restore(staged)
            ScanStore.shared.load()
            resumeAfterFailedLogOut(nil)
            throw LogOutError.refused((error as? LogOutProblem)?.description ?? error.localizedDescription)
        }
        // The database is cleared. What's left is removed in turn, and a leftover folder is harmless.
        try? LogOutScans.discard(staged)
        ScanStore.shared.load()
        for key in Self.personalDefaults { UserDefaults.standard.removeObject(forKey: key) }
        chat.clear()
        health.disconnect()
        bridge.forget()
        bridge.setSyncPaused(false)
        profile = nil
        revision += 1
        logOut = .idle
    }

    /// Lets the connection and the screens carry on after a logout that cleared nothing.
    private func resumeAfterFailedLogOut(_ summary: LogOutSummary?) {
        bridge.setSyncPaused(false)
        bridge.connect()
        logOut = summary.map { .failed($0) } ?? .idle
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

    /// Saves who they are, their targets and a template plan (D-028). When Apple Health was asked for weight during
    /// onboarding, connects it and reads its history; a weight left as Health gave it comes in with that history instead
    /// of being saved twice, and is saved after all if Health doesn't bring it.
    func finishOnboarding(
        _ profile: Profile, weightKg: Double?, weekdays: Set<Int>, connectsHealth: Bool = false, healthWeighIn: WeighIn? = nil
    ) {
        let today = Day.string(.now)
        let fromHealth = connectsHealth ? healthWeighIn : nil
        let weighIn = weightKg.map { OnboardingWeighIn.plan(weightKg: $0, health: fromHealth, units: profile.units) }
        do {
            try store.start(profile, weightKg: weightKg, today: today, weekdays: weekdays, savesWeighIn: weighIn?.savesAtStart ?? true)
        } catch {
            assertionFailure("Couldn't save onboarding: \(error)")
        }
        changed()
        guard connectsHealth else { return }
        Task {
            await health.connect(into: store)
            if let weightKg, let weighIn, weighIn.savesAfterImport(stored: (try? store.all(WeighIn.self)) ?? []) {
                _ = try? store.logWeighIn(kg: weightKg, day: today)
            }
            changed()
        }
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
