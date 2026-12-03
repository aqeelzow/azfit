import AZModel
import AZStore
import Foundation

/// Everything the phone and the bridge send each other. On the wire: `{"type": "...", ...fields}`.
public enum Message: Sendable, Equatable {
    /// Phone to bridge, first thing after connecting.
    case hello(Hello)
    /// Bridge to phone: after hello, and whenever something the phone shows changes (signed out, another account).
    case status(BridgeStatus)
    /// Phone to bridge: run a Div job.
    case request(Request)
    /// Bridge to phone: the answer to a request, matched by `id`.
    case response(Response)
    /// Phone to bridge: stop the request with this ID. A bridge from before this skips it and finishes the job anyway.
    case cancel(UUID)
}

public struct Hello: Codable, Sendable, Equatable {
    public var wireVersion: Int
    public var phoneName: String
    /// Which pairing this phone holds, so the bridge can show its name next to it.
    public var pairingID: UUID?

    public init(phoneName: String, pairingID: UUID? = nil, wireVersion: Int = WireVersion.current) {
        self.wireVersion = wireVersion
        self.phoneName = phoneName
        self.pairingID = pairingID
    }
}

public struct BridgeStatus: Codable, Sendable, Equatable {
    public var wireVersion: Int
    public var bridgeName: String
    /// Whether Div can run on `account`. Named for Claude on the wire, whichever account it is.
    public var claude: ClaudeStatus
    /// The account Div runs on (D-040). Nil from a bridge older than the choice, or one newer than this app knows.
    public var account: DivAccount?
    /// Whether this bridge takes custom foods in sync. Missing from a bridge older than that, which reads as false: the
    /// phone keeps those foods and sends them once a bridge says it can take them.
    public var customFoods: Bool

    public init(
        bridgeName: String, claude: ClaudeStatus, account: DivAccount? = nil, customFoods: Bool = true,
        wireVersion: Int = WireVersion.current
    ) {
        self.wireVersion = wireVersion
        self.bridgeName = bridgeName
        self.claude = claude
        self.account = account
        self.customFoods = customFoods
    }

    private enum CodingKeys: String, CodingKey { case wireVersion, bridgeName, claude, account, customFoods }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wireVersion = try c.decode(Int.self, forKey: .wireVersion)
        bridgeName = try c.decode(String.self, forKey: .bridgeName)
        claude = try c.decode(ClaudeStatus.self, forKey: .claude)
        account = try c.decodeIfPresent(String.self, forKey: .account).flatMap(DivAccount.init(rawValue:))
        customFoods = try c.decodeIfPresent(Bool.self, forKey: .customFoods) ?? false
    }

    /// One sentence for the phone's connection card. Names the account when the bridge said which one it is.
    public var detail: String {
        switch claude {
        case .ready: account.map { "\($0.name) is signed in. Div is ready." } ?? "Div is ready."
        case .signedOut: "\(account?.name ?? "Div") is signed out. Sign in from the AZfit Bridge menu."
        case .notInstalled:
            account.map { "Install \($0.toolName) on your Mac, then sign in." } ?? "Finish setting up Div from the AZfit Bridge menu."
        case .unknown: "Checking \(account?.name ?? "Div") on your Mac."
        }
    }

    /// A few words for the chat header when Div can't answer.
    public var shortProblem: String? {
        switch claude {
        case .ready: nil
        case .signedOut: "\(account?.name ?? "Div") signed out"
        case .notInstalled: "\(account?.toolName ?? "Div") not installed"
        case .unknown: "Checking \(account?.name ?? "Div")…"
        }
    }
}

/// The kind of account Div runs on, chosen in the bridge's menu (D-040).
public enum DivAccount: String, Codable, Sendable, Equatable, CaseIterable {
    case chatGPT = "chatgpt"
    case claude

    public var name: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        }
    }

    /// The command line tool that runs Div on it.
    public var toolName: String {
        switch self {
        case .chatGPT: "Codex"
        case .claude: "Claude Code"
        }
    }
}

/// Whether the bridge can run Div: the chosen account's command line tool is installed and signed in.
public enum ClaudeStatus: String, Codable, Sendable, Equatable {
    case ready
    case signedOut = "signed_out"
    case notInstalled = "not_installed"
    case unknown

    public var label: String {
        switch self {
        case .ready: "Signed in"
        case .signedOut: "Signed out"
        case .notInstalled: "Not installed"
        case .unknown: "Checking…"
        }
    }
}

public struct Request: Codable, Sendable, Equatable {
    public var id: UUID
    public var job: Job
    /// Whose data (`Profile.id`): the bridge keeps a database per person (D-024). Nil before onboarding.
    public var person: UUID?

    public init(id: UUID = UUID(), job: Job, person: UUID? = nil) {
        self.id = id
        self.job = job
        self.person = person
    }
}

/// What the phone asks for. More jobs join as the screens need them.
public enum Job: Sendable, Equatable {
    case chat(ChatRequest)
    /// Send the phone's new rows and get the bridge's back (D-006).
    case sync(SyncPush)
    /// Review a finished workout (already synced): Div's note and next time's loads, saved on the bridge.
    case sessionReview(SessionReviewRequest)
    /// Estimate a meal from its photo. Nothing is saved: the phone logs the meal once the person says so (D-032).
    case estimateMeal(MealPhotoRequest)
    /// Revise an estimate with the person's answer to Div's question, without the photo.
    case reviseMeal(MealRevisionRequest)
    /// Who has an account on this Mac, for signing in on a new phone.
    case people
    /// Everything the bridge holds for the request's person, to restore them on this phone.
    case restore
    /// Backup the phone's complete local database to the bridge before logout.
    case logoutBackup(SyncBatch)

    /// A job Div works on: it takes a while and must not run twice. If the connection drops first, the phone asks
    /// again with the same request ID and the bridge hands over the one answer.
    public var asksDiv: Bool {
        switch self {
        case .chat, .sessionReview, .estimateMeal, .reviseMeal: true
        case .sync, .people, .restore, .logoutBackup: false
        }
    }
}

/// A person the bridge keeps data for, as the sign-in list shows them.
public struct PersonSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String?
    public var goal: Goal
    public var trainingDays: Int
    /// The day they started.
    public var joined: String
    /// The latest day anything was logged.
    public var lastActive: String?

    public init(id: UUID, name: String?, goal: Goal, trainingDays: Int, joined: String, lastActive: String?) {
        self.id = id
        self.name = name
        self.goal = goal
        self.trainingDays = trainingDays
        self.joined = joined
        self.lastActive = lastActive
    }
}

/// A person's whole database, and how far the bridge got with a phone's writes (so the new phone numbers after it).
public struct RestoreReply: Codable, Sendable, Equatable {
    public var snapshot: SyncBatch
    public var phoneReceived: Int64

    public init(snapshot: SyncBatch, phoneReceived: Int64) {
        self.snapshot = snapshot
        self.phoneReceived = phoneReceived
    }
}

/// Div's meal estimate with the totals added up in code (D-010). Log `totals`, never the model's own sums.
public struct MealEstimateReply: Codable, Sendable, Equatable {
    public var estimate: MealEstimate
    public var totals: MealTotals
    /// What the bridge's checks noticed: items that don't add up, a total outside Div's range.
    public var warnings: [String]

    public init(estimate: MealEstimate, totals: MealTotals, warnings: [String] = []) {
        self.estimate = estimate
        self.totals = totals
        self.warnings = warnings
    }
}

public struct SessionReviewRequest: Codable, Sendable, Equatable {
    public var workoutID: UUID

    public init(workoutID: UUID) {
        self.workoutID = workoutID
    }
}

/// What the session review decided. Its note and changes also arrive with the next sync.
public struct SessionReviewReply: Codable, Sendable, Equatable {
    public var note: String
    /// Load changes applied now, and ones waiting for the person.
    public var applied: Int
    public var proposed: Int

    public init(note: String, applied: Int, proposed: Int) {
        self.note = note
        self.applied = applied
        self.proposed = proposed
    }
}

/// The phone's rows since the bridge last confirmed, and how far the phone has the bridge's rows.
public struct SyncPush: Codable, Sendable, Equatable {
    public var batch: SyncBatch
    /// The last bridge sequence the phone has.
    public var since: Int64

    public init(batch: SyncBatch, since: Int64) {
        self.batch = batch
        self.since = since
    }
}

/// The bridge's rows after `since`, and how far the bridge now has the phone's.
public struct SyncPull: Codable, Sendable, Equatable {
    public var batch: SyncBatch
    public var received: Int64

    public init(batch: SyncBatch, received: Int64) {
        self.batch = batch
        self.received = received
    }
}

public struct Response: Codable, Sendable, Equatable {
    public var id: UUID
    public var outcome: Outcome

    public init(id: UUID, outcome: Outcome) {
        self.id = id
        self.outcome = outcome
    }
}

public enum Outcome: Sendable, Equatable {
    case chat(ChatReply)
    case synced(SyncPull)
    case sessionReviewed(SessionReviewReply)
    /// The answer to `estimateMeal` and `reviseMeal`.
    case mealEstimated(MealEstimateReply)
    case people([PersonSummary])
    case restored(RestoreReply)
    case backupConfirmed(Int)
    /// The job couldn't run: Claude is signed out, timed out, or answered something invalid.
    case failed(String)
}

/// Div's chat answer as the phone shows it: the reply, and each change with the bridge's verdict.
public struct ChatReply: Codable, Sendable, Equatable {
    public var reply: String
    public var changes: [Checked<Proposal>]
    public var remember: [String]
    public var model: String
    /// The saved `DivChange` ID for each of `changes`, for Undo and Approve (nil when refused or not saved).
    /// Named so the snake_case JSON keys round-trip (`saved`, not `change_i_ds`).
    public var saved: [UUID?]

    public init(reply: String, changes: [Checked<Proposal>] = [], remember: [String] = [], model: String, saved: [UUID?] = []) {
        self.reply = reply
        self.changes = changes
        self.remember = remember
        self.model = model
        self.saved = saved
    }

    private enum CodingKeys: String, CodingKey { case reply, changes, remember, model, saved }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reply = try c.decode(String.self, forKey: .reply)
        changes = try c.decode([Checked<Proposal>].self, forKey: .changes)
        remember = try c.decode([String].self, forKey: .remember)
        model = try c.decode(String.self, forKey: .model)
        saved = try c.decodeIfPresent([UUID?].self, forKey: .saved) ?? []
    }
}

// MARK: - Coding

private enum TypeKey: String, CodingKey {
    case type
}

extension Message: Codable {
    private enum Kind: String, Codable {
        case hello, status, request, response, cancel
    }

    private struct Cancel: Codable { var id: UUID }

    public init(from decoder: any Decoder) throws {
        switch try decoder.container(keyedBy: TypeKey.self).decode(Kind.self, forKey: .type) {
        case .hello: self = .hello(try Hello(from: decoder))
        case .status: self = .status(try BridgeStatus(from: decoder))
        case .request: self = .request(try Request(from: decoder))
        case .response: self = .response(try Response(from: decoder))
        case .cancel: self = .cancel(try Cancel(from: decoder).id)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: TypeKey.self)
        switch self {
        case .hello(let value):
            try container.encode(Kind.hello, forKey: .type)
            try value.encode(to: encoder)
        case .status(let value):
            try container.encode(Kind.status, forKey: .type)
            try value.encode(to: encoder)
        case .request(let value):
            try container.encode(Kind.request, forKey: .type)
            try value.encode(to: encoder)
        case .response(let value):
            try container.encode(Kind.response, forKey: .type)
            try value.encode(to: encoder)
        case .cancel(let id):
            try container.encode(Kind.cancel, forKey: .type)
            try Cancel(id: id).encode(to: encoder)
        }
    }
}

extension Job: Codable {
    private enum Keys: String, CodingKey {
        // Swift names: the wire coder (DivJSON) makes them snake_case, and a snake_case raw value wouldn't read back.
        case kind, chat, sync, sessionReview, estimateMeal, reviseMeal, batch
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "chat": self = .chat(try container.decode(ChatRequest.self, forKey: .chat))
        case "sync": self = .sync(try container.decode(SyncPush.self, forKey: .sync))
        case "session_review": self = .sessionReview(try container.decode(SessionReviewRequest.self, forKey: .sessionReview))
        case "estimate_meal": self = .estimateMeal(try container.decode(MealPhotoRequest.self, forKey: .estimateMeal))
        case "revise_meal": self = .reviseMeal(try container.decode(MealRevisionRequest.self, forKey: .reviseMeal))
        case "people": self = .people
        case "restore": self = .restore
        case "logout_backup": self = .logoutBackup(try container.decode(SyncBatch.self, forKey: .batch))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "unknown job \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .chat(let request):
            try container.encode("chat", forKey: .kind)
            try container.encode(request, forKey: .chat)
        case .sync(let push):
            try container.encode("sync", forKey: .kind)
            try container.encode(push, forKey: .sync)
        case .sessionReview(let request):
            try container.encode("session_review", forKey: .kind)
            try container.encode(request, forKey: .sessionReview)
        case .estimateMeal(let request):
            try container.encode("estimate_meal", forKey: .kind)
            try container.encode(request, forKey: .estimateMeal)
        case .reviseMeal(let request):
            try container.encode("revise_meal", forKey: .kind)
            try container.encode(request, forKey: .reviseMeal)
        case .people: try container.encode("people", forKey: .kind)
        case .restore: try container.encode("restore", forKey: .kind)
        case .logoutBackup(let batch):
            try container.encode("logout_backup", forKey: .kind)
            try container.encode(batch, forKey: .batch)
        }
    }
}

extension Outcome: Codable {
    private enum Keys: String, CodingKey {
        case kind, chat, synced, error, sessionReviewed, mealEstimated, people, restored, backupConfirmed
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "chat": self = .chat(try container.decode(ChatReply.self, forKey: .chat))
        case "synced": self = .synced(try container.decode(SyncPull.self, forKey: .synced))
        case "session_reviewed": self = .sessionReviewed(try container.decode(SessionReviewReply.self, forKey: .sessionReviewed))
        case "meal_estimated": self = .mealEstimated(try container.decode(MealEstimateReply.self, forKey: .mealEstimated))
        case "people": self = .people(try container.decode([PersonSummary].self, forKey: .people))
        case "restored": self = .restored(try container.decode(RestoreReply.self, forKey: .restored))
        case "backup_confirmed": self = .backupConfirmed(try container.decode(Int.self, forKey: .backupConfirmed))
        case "failed": self = .failed(try container.decode(String.self, forKey: .error))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "unknown outcome \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .chat(let reply):
            try container.encode("chat", forKey: .kind)
            try container.encode(reply, forKey: .chat)
        case .people(let people):
            try container.encode("people", forKey: .kind)
            try container.encode(people, forKey: .people)
        case .restored(let reply):
            try container.encode("restored", forKey: .kind)
            try container.encode(reply, forKey: .restored)
        case .backupConfirmed(let rows):
            try container.encode("backup_confirmed", forKey: .kind)
            try container.encode(rows, forKey: .backupConfirmed)
        case .synced(let pull):
            try container.encode("synced", forKey: .kind)
            try container.encode(pull, forKey: .synced)
        case .sessionReviewed(let reply):
            try container.encode("session_reviewed", forKey: .kind)
            try container.encode(reply, forKey: .sessionReviewed)
        case .mealEstimated(let reply):
            try container.encode("meal_estimated", forKey: .kind)
            try container.encode(reply, forKey: .mealEstimated)
        case .failed(let message):
            try container.encode("failed", forKey: .kind)
            try container.encode(message, forKey: .error)
        }
    }
}
