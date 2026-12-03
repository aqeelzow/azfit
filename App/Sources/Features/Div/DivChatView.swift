import AZSync
import SwiftUI

/// Chat with Div, through AZfit Bridge on the Mac. When Div changes the plan from a message, the change shows
/// as a card under its reply.
/// Design: design/source/src/Coach.html
struct DivChatView: View {
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @State private var draft = ""
    @FocusState private var isTyping: Bool

    private var chat: ChatSession { environment.chat }
    private var bridge: BridgeConnection { environment.bridge }

    var body: some View {
        VStack(spacing: 0) {
            TopBar {
                BackButton()
            } center: {
                Button {
                    router.push(.connectMac)
                } label: {
                    TopBarTitle(title: "Div", subtitle: subtitle)
                }
                .buttonStyle(.plain)
            } trailing: {
                IconButton(systemImage: "brain", label: "What Div Knows") { router.push(.memory) }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !bridge.isReady {
                        BridgeStatusCard()
                        if bridge.code == nil {
                            PillButton(title: "Connect your Mac", trailingImage: "chevron.right", style: .fill) { router.push(.connectMac) }
                        }
                    }
                    if chat.entries.isEmpty {
                        DivSays(text: "Ask me why anything changed, tell me what hurts, or ask for a change to your plan.")
                    }
                    ChatEntries(entries: chat.entries)
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.top, 22)
                .padding(.bottom, 16)
                .animation(.snappy(duration: 0.2), value: chat.entries)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)

            composer
        }
        .azScreen()
    }

    private var subtitle: String {
        switch bridge.state {
        case .connected(let status): status.shortProblem ?? "on \(status.bridgeName)"
        case .connecting: "Connecting…"
        case .offline: "Mac offline"
        case .unpaired: "Not connected"
        }
    }

    private func send() {
        let text = draft
        draft = ""
        Task { await chat.send(text) }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Chip(title: "Why did my calories change?") { draft = "Why did my calories change?" }
                    Chip(title: "What did you change?") { router.push(.divLog) }
                }
                .padding(.horizontal, AZSpacing.gutter)
            }
            .scrollIndicators(.hidden)

            HStack(spacing: 8) {
                IconButton(systemImage: "plus", label: "Attach photo", size: 52) { router.present(.snap) }
                HStack(spacing: 8) {
                    TextField("Message Div", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.az(15.5))
                        .textFieldStyle(.plain)
                        .focused($isTyping)
                        // Return adds a new line; the arrow button sends.
                        .submitLabel(.return)
                    Button {
                        router.present(.voice)
                    } label: {
                        Image(systemName: "mic").font(.system(size: 18, weight: .medium)).foregroundStyle(AZColor.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Talk")
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .frame(minHeight: 52)
                .background(AZColor.fill, in: .rect(cornerRadius: 18, style: .continuous))
                if chat.isWaiting {
                    Button(action: chat.stop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(AZColor.accent, in: .rect(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop")
                } else {
                    Button(action: send) {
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
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var canSend: Bool {
        bridge.isReady && !chat.isWaiting && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

#Preview {
    NavigationStack { DivChatView() }.environment(Router()).environment(AppEnvironment.preview())
}
