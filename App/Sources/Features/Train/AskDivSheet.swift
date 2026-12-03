import AZModel
import AZSync
import SwiftUI

/// Asking Div during a workout, over the workout screen. The message carries the exercise in progress as it is when it's
/// sent. The workout and its rest timer keep running underneath.
struct AskDivSheet: View {
    /// The question Div asked that was answered with "Chat".
    struct Request: Identifiable {
        let id = UUID()
        var question: String?
    }

    var request: Request
    var exercise: String
    var suggestions: [String]
    /// The workout right now, read on every send.
    var context: () -> WorkoutContext?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTyping: Bool

    private var chat: ChatSession { environment.chat }
    private var bridge: BridgeConnection { environment.bridge }
    private var draft: String { environment.live.coach.draft }

    var body: some View {
        @Bindable var live = environment.live
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                DivAvatar(size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask Div").font(.az(17, .heavy))
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let left = environment.live.restEnds.map { $0.timeIntervalSince(timeline.date) } ?? 0
                        Text(left > 0 ? "Rest \(WorkoutView.clock(left)) · \(exercise)" : exercise)
                            .font(.az(13, .medium)).foregroundStyle(AZColor.muted).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer()
                IconButton(systemImage: "xmark", label: "Close") { dismiss() }
            }
            .padding(.horizontal, AZSpacing.gutter)
            .padding(.top, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let problem {
                        Text(problem).font(.az(14)).foregroundStyle(AZColor.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AZColor.fill, in: .rect(cornerRadius: AZRadius.row, style: .continuous))
                    }
                    ChatEntries(entries: chat.entries.filter { $0.date >= environment.live.startedAt })
                    if let question = request.question { DivSays(text: "\(question) Tell me more.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .scrollDismissesKeyboard(.interactively)

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(suggestions, id: \.self) { text in
                        Chip(title: text) { ask(text) }.disabled(chat.isWaiting)
                    }
                }
                .padding(.horizontal, AZSpacing.gutter)
            }
            .scrollIndicators(.hidden)
            .padding(.bottom, 12)

            HStack(spacing: 8) {
                TextField("Ask About This Exercise", text: $live.coach.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.az(15.5))
                    .focused($isTyping)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(AZColor.fill, in: .rect(cornerRadius: 18, style: .continuous))
                Button {
                    ask(draft)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(canSend ? AZColor.accent : AZColor.accentSoft, in: .rect(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .azScreen()
        .presentationDetents([.fraction(0.72), .large])
        .presentationDragIndicator(.visible)
    }

    private var canSend: Bool {
        bridge.isReady && !chat.isWaiting && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Why Div can't answer right now. The typed question stays either way.
    private var problem: String? {
        switch bridge.state {
        case .unpaired: "Div answers through your Mac, which isn't connected to this phone yet. Your question stays here."
        case .connecting: "Connecting to your Mac. Your question stays here."
        case .offline: "Can't reach your Mac, so Div can't answer right now. Your question stays here."
        case .connected(let status): status.claude == .ready ? nil : "\(status.detail) Your question stays here."
        }
    }

    /// Sends now, or leaves the question in the field when Div can't be reached or couldn't answer.
    private func ask(_ text: String) {
        environment.live.coach.draft = text
        guard canSend else { return }
        environment.live.coach.draft = ""
        isTyping = false
        let live = environment.live
        let workout = context()
        Task {
            if await !chat.send(text, workout: workout), live.coach.draft.isEmpty { live.coach.draft = text }
        }
    }
}
