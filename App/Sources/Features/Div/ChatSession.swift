import AZModel
import AZSync
import Foundation
import Observation

/// The conversation with Div: what you said, what Div answered, and the changes it made on the way.
@MainActor
@Observable
final class ChatSession {
    struct Entry: Identifiable, Equatable {
        enum Kind: Equatable {
            case mine(String)
            case div(ChatReply)
            /// Div couldn't answer (Mac asleep, account signed out). Shown quietly, not as Div talking.
            case problem(String)
            /// The person stopped Div's answer. Their message stays; there is no reply.
            case stopped
        }

        let id = UUID()
        let kind: Kind
        let date: Date
    }

    private(set) var entries: [Entry] = []
    private(set) var isWaiting = false
    private let bridge: BridgeConnection
    /// The question Div is answering, so Stop can cancel it.
    private var asking: Task<Outcome, any Error>?
    /// Called when a reply saved changes on the Mac, so the app syncs them back and screens refresh.
    var onChange: () -> Void = {}
    /// Called when a message is sent, and with Div's answer, so the app can notify someone who left meanwhile.
    var onSend: () -> Void = {}
    var onReply: (String) -> Void = { _ in }

    init(bridge: BridgeConnection) {
        self.bridge = bridge
    }

    /// Forgets the conversation on this phone when logging out. The Mac keeps its copy.
    func clear() {
        entries = []
    }

    /// Stops the answer Div is working on. The message stays in the conversation, marked as stopped.
    func stop() {
        asking?.cancel()
    }

    /// Sends a message, with the exercise in progress when asked mid-workout. False when Div couldn't answer.
    @discardableResult
    func send(_ text: String, workout: WorkoutContext? = nil) async -> Bool {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !isWaiting else { return false }
        let request = ChatRequest(message: message, history: history, workout: workout)
        entries.append(Entry(kind: .mine(message), date: .now))
        isWaiting = true
        defer { isWaiting = false }
        onSend()
        let bridge = bridge
        let asking = Task { try await bridge.ask(.chat(request)) }
        self.asking = asking
        defer { self.asking = nil }
        do {
            switch try await asking.value {
            case .chat(let reply):
                entries.append(Entry(kind: .div(reply), date: .now))
                onReply(reply.reply)
                if reply.saved.contains(where: { $0 != nil }) || !reply.remember.isEmpty { onChange() }
                return true
            case .failed(let reason): entries.append(Entry(kind: .problem(reason), date: .now))
            case .synced, .sessionReviewed, .mealEstimated, .people, .restored, .backupConfirmed: break
            }
        } catch is CancellationError {
            entries.append(Entry(kind: .stopped, date: .now))
        } catch {
            entries.append(Entry(kind: .problem("\(error)"), date: .now))
        }
        return false
    }

    /// What Div sees of the conversation so far. Problems are left out: Div never said them.
    var history: [ChatMessage] {
        entries.compactMap { entry in
            switch entry.kind {
            case .mine(let text): ChatMessage(role: .user, text: text)
            case .div(let reply): ChatMessage(role: .div, text: reply.reply)
            case .problem, .stopped: nil
            }
        }
    }
}
