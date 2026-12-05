import AZModel
import AZStore
import Foundation
import Network
import Observation

/// Where the phone keeps its pairing code (the Keychain in the app, memory in tests and previews).
public protocol PairingStorage: Sendable {
    func load() -> PairingCode?
    func save(_ code: PairingCode?)
}

public final class MemoryPairingStorage: PairingStorage, @unchecked Sendable {
    private var code: PairingCode?
    public init(_ code: PairingCode? = nil) { self.code = code }
    public func load() -> PairingCode? { code }
    public func save(_ code: PairingCode?) { self.code = code }
}

/// The phone's view of its Mac: paired or not, connected or not, and Claude's status there.
/// Keeps reconnecting while the app is open, so screens only read `state` and call `ask`.
@MainActor
@Observable
public final class BridgeConnection {
    public enum State: Equatable, Sendable {
        case unpaired
        case connecting
        case connected(BridgeStatus)
        /// Paired, but the Mac can't be reached right now. The reason is for the screen.
        case offline(String)
    }

    public private(set) var state: State = .unpaired
    public private(set) var code: PairingCode?
    public let phoneName: String

    /// True when Div can answer right now.
    public var isReady: Bool {
        if case .connected(let status) = state { return status.claude == .ready }
        return false
    }

    public var bridgeName: String? { code?.bridgeName }

    /// The phone's database. Set it and every connection starts with a sync, and `ask` sends whose data it is.
    @ObservationIgnored public var store: AZStore?
    /// Called after a sync brought in rows from the Mac, so the app can refresh what depends on them.
    @ObservationIgnored public var onPulled: (() -> Void)?
    /// Set while a logout clears this phone: nothing syncs until it's lifted.
    public private(set) var syncPaused = false
    /// When the last sync finished.
    public private(set) var lastSynced: Date?
    /// How many questions Div is still working on. The app asks iOS for background time while there are any.
    public private(set) var answering = 0
    public var isAnswering: Bool { answering > 0 }

    @ObservationIgnored private let storage: any PairingStorage
    @ObservationIgnored private var link: BridgeLink?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private let retryDelays: [Duration]
    @ObservationIgnored private var monitor: NWPathMonitor?
    /// Waits between reconnect attempts: quick at first, then settling at 10 seconds. Reset by a success.
    public nonisolated static let defaultRetryDelays: [Duration] = [
        .milliseconds(500), .seconds(1), .seconds(2), .seconds(5), .seconds(10),
    ]
    /// How long a dropped question waits for the Mac to come back before giving up. Time the app spends suspended
    /// barely counts, so an answer is still collected after a long break.
    @ObservationIgnored private let patience: Duration

    public init(
        storage: any PairingStorage, phoneName: String, retryDelays: [Duration] = BridgeConnection.defaultRetryDelays,
        patience: Duration = .seconds(90)
    ) {
        self.patience = patience
        self.storage = storage
        self.phoneName = phoneName
        self.retryDelays = retryDelays
        code = storage.load()
        state = code == nil ? .unpaired : .offline("Not connected yet.")
    }

    /// Pairs with a code from the bridge (scanned or pasted) and connects.
    public func pair(text: String) throws(PairingCode.Failure) {
        let code = try PairingCode(text: text)
        storage.save(code)
        self.code = code
        attempt = 0
        connect()
    }

    public func forget() {
        storage.save(nil)
        code = nil
        stop()
        state = .unpaired
    }

    /// Connects now if paired and not already connected. Call when the app comes to the foreground.
    public func connect() {
        guard let code else { return }
        if case .connected = state { return }
        if case .connecting = state { return }
        work?.cancel()
        link?.close()
        watchNetwork()
        let link = BridgeLink(code: code, phoneName: phoneName)
        self.link = link
        state = .connecting
        work = Task { [weak self] in
            do {
                let status = try await link.connect()
                guard !Task.isCancelled else { return link.close() }
                self?.connected(status)
                for await event in link.events {
                    switch event {
                    case .status(let status): self?.state = .connected(status)
                    case .disconnected(let reason): self?.lost(reason)
                    }
                }
            } catch {
                self?.lost("\(error)")
            }
        }
    }

    /// Stops connecting. Call when the app goes to the background.
    public func stop() {
        monitor?.cancel()
        monitor = nil
        work?.cancel()
        work = nil
        link?.close()
        link = nil
        if code != nil { state = .offline("Not connected.") }
    }

    /// Asks Div something through the bridge. Syncs first, so Div reads the latest. A session review needs the workout
    /// on the bridge, so it fails if that sync does.
    public func ask(_ job: Job) async throws -> Outcome {
        switch job {
        case .sync, .estimateMeal, .reviseMeal, .people, .restore, .logoutBackup: break
        case .sessionReview: try await sync()
        case .chat: try? await sync()
        }
        guard job.asksDiv else { return try await send(job) }
        answering += 1
        defer { answering -= 1 }
        return try await sendUntilAnswered(job)
    }

    /// Sends one of Div's jobs, and if the connection drops before the answer (the person left the app, the network
    /// blinked), asks again for the same answer once reconnected.
    private func sendUntilAnswered(_ job: Job) async throws -> Outcome {
        guard var link, case .connected = state else {
            throw BridgeLink.Failure.disconnected(offlineReason ?? "Your Mac isn't connected.")
        }
        let request = Request(job: job, person: try store?.profile()?.id)
        var resends = 0
        while true {
            do {
                return try await link.ask(request)
            } catch {
                if error is CancellationError || Task.isCancelled {
                    // The bridge may be running it on a link that has since dropped: tell whichever is current.
                    self.link?.cancel(request.id)
                    throw CancellationError()
                }
                resends += 1
                guard resends <= 20 else { throw error }
                link = try await replacement(for: link, otherwise: error)
            }
        }
    }

    /// The next connected link after `dead`, or `error` when none comes within `patience`.
    private func replacement(for dead: BridgeLink, otherwise error: any Error) async throws -> BridgeLink {
        let step = Duration.milliseconds(100)
        var waited = Duration.zero
        while waited < patience, code != nil {
            if let link, link !== dead, case .connected = state { return link }
            try await Task.sleep(for: step)
            waited += step
        }
        throw error
    }

    public func setSyncPaused(_ paused: Bool) {
        syncPaused = paused
    }

    /// Sends the phone's new rows to the bridge and brings back the bridge's (Div's changes), until both are caught up.
    public func sync() async throws {
        guard !syncPaused, let store, let person = try store.profile()?.id else { return }
        var more = true
        var pulled = false
        defer { if pulled { onPulled?() } }
        while more {
            let batch = try store.outgoingChanges(to: Self.bridgePeer, customFoods: bridgeTakesCustomFoods)
            let since = try store.receivedSeq(from: Self.bridgePeer)
            guard case .synced(let pull) = try await send(.sync(SyncPush(batch: batch, since: since)), person: person) else {
                throw BridgeLink.Failure.disconnected("The bridge didn't sync.")
            }
            try store.apply(pull.batch, from: Self.bridgePeer)
            if !pull.batch.rows.isEmpty { pulled = true }
            try store.setAcknowledged(pull.received, by: Self.bridgePeer)
            more = batch.more || pull.batch.more
        }
        lastSynced = .now
    }

    public static let bridgePeer = "bridge"

    private var bridgeTakesCustomFoods: Bool {
        if case .connected(let status) = state { return status.customFoods }
        return false
    }

    /// The people this Mac keeps data for, for signing in on a new phone.
    public func people() async throws -> [PersonSummary] {
        switch try await send(.people) {
        case .people(let people): return people
        case .failed(let reason): throw BridgeLink.Failure.disconnected(reason)
        default: throw BridgeLink.Failure.disconnected("The bridge didn't list anyone.")
        }
    }

    /// Signs in as `person` on this phone: copies everything the Mac holds for them here, then syncs as usual.
    public func restore(_ person: UUID) async throws {
        guard let store else { return }
        switch try await send(.restore, person: person) {
        case .restored(let reply):
            try store.restore(reply.snapshot, phoneSeqOnBridge: reply.phoneReceived, from: Self.bridgePeer)
            try await sync()
        case .failed(let reason): throw BridgeLink.Failure.disconnected(reason)
        default: throw BridgeLink.Failure.disconnected("The bridge didn't send your data.")
        }
    }

    /// Sends the complete local snapshot, then requires the bridge to confirm how many rows it stored.
    public func backupForLogout() async throws {
        guard let store, let person = try store.profile()?.id else {
            throw BridgeLink.Failure.disconnected("Finish setting up AZfit before logging out.")
        }
        // Sync first, so the Mac's newer changes (Div's, say) reach this phone before its full copy goes back.
        try await sync()
        let snapshot = try store.snapshot()
        switch try await send(.logoutBackup(snapshot), person: person) {
        case .backupConfirmed(let count) where count == snapshot.rows.count:
            // The Mac now holds everything through this snapshot, custom foods too. Persist that.
            try store.confirmBackup(through: snapshot.lastSeq, by: Self.bridgePeer)
            return
        case .failed(let reason): throw BridgeLink.Failure.disconnected(reason)
        default: throw BridgeLink.Failure.disconnected("The Mac didn't confirm the complete backup.")
        }
    }

    private func send(_ job: Job, person: UUID? = nil) async throws -> Outcome {
        guard let link, case .connected = state else {
            throw BridgeLink.Failure.disconnected(offlineReason ?? "Your Mac isn't connected.")
        }
        let person = try person ?? store?.profile()?.id
        return try await link.ask(job, person: person)
    }

    public var offlineReason: String? {
        if case .offline(let reason) = state { return reason }
        return nil
    }

    private func connected(_ status: BridgeStatus) {
        attempt = 0
        state = .connected(status)
        Task { try? await sync() }
    }

    /// Retries at once when the network comes back (the first report is just the current state).
    private func watchNetwork() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        let (paths, sink) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { sink.yield($0.status == .satisfied) }
        monitor.start(queue: .global())
        Task { [weak self] in
            var wasSatisfied: Bool?
            for await satisfied in paths {
                defer { wasSatisfied = satisfied }
                guard let self, self.monitor === monitor else { return }
                if satisfied, wasSatisfied == false, case .offline = self.state {
                    self.attempt = 0
                    self.connect()
                }
            }
        }
    }

    private func lost(_ reason: String) {
        guard !Task.isCancelled, code != nil else { return }
        state = .offline(reason)
        let delay = retryDelays[min(attempt, retryDelays.count - 1)]
        attempt += 1
        work = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }
}
