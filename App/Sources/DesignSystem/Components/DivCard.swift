import SwiftUI

/// Div popping up from the bottom with one line or one question. Answers are optional: without them it's just something
/// to read. Swipe it down to put it away. Lavender when Div changed something or is asking, like `DivNote`.
struct DivCard: View {
    struct Answer: Identifiable {
        var title: String
        /// The answers that decide something are filled in. "Chat" isn't.
        var isMain = true
        var action: () -> Void
        var id: String { title }
    }

    var text: String
    var mood: DivAvatar.Mood = .curious
    var tone: DivNote<EmptyView>.Tone = .change
    var answers: [Answer] = []
    var onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                DivAvatar(size: 44, mood: mood)
                    .scaleEffect(arrived || reduceMotion ? 1 : 0.5, anchor: .bottom)
                    .rotationEffect(.degrees(arrived || reduceMotion ? 0 : -14), anchor: .bottom)
                Text(text)
                    .font(.az(15, .semibold))
                    .foregroundStyle(AZColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Div: \(text)")
            .accessibilityAction(named: "Dismiss", onDismiss)
            if !answers.isEmpty {
                HStack(spacing: 8) {
                    ForEach(answers) { answer in
                        Button(action: answer.action) {
                            Text(answer.title)
                                .font(.az(15, .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .foregroundStyle(answer.isMain ? AZColor.buttonInk : AZColor.ink)
                                .background(
                                    answer.isMain ? AZColor.button : AZColor.card, in: .rect(cornerRadius: 15, style: .continuous)
                                )
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(tone == .change ? AZColor.divTint : AZColor.fill, in: .rect(cornerRadius: 24, style: .continuous))
        .shadow(color: AZColor.navShadow, radius: 14, y: 6)
        .offset(y: drag)
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { drag = max(0, $0.translation.height) }
                .onEnded { value in
                    if value.translation.height > 40 || value.predictedEndTranslation.height > 120 {
                        onDismiss()
                    } else {
                        withAnimation(.snappy(duration: 0.2)) { drag = 0 }
                    }
                }
        )
        .accessibilityAction(.escape, onDismiss)
        .task {
            AccessibilityNotification.Announcement("Div: \(text)").post()
            withAnimation(.spring(duration: 0.5, bounce: 0.5).delay(0.08)) { arrived = true }
        }
    }

    /// How it comes and goes: a short bouncy slide, or a fade with Reduce Motion.
    static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.28)
    }
}

#Preview {
    VStack(spacing: 16) {
        DivCard(
            text: "You got 8 at 100 lb. Did that feel easy?",
            answers: [.init(title: "Yes") {}, .init(title: "No") {}, .init(title: "Chat", isMain: false) {}]
        ) {}
        DivCard(text: "You got 12 at 100 lb with 3 left. Go to 105.", mood: .proud) {}
        DivCard(text: "You got 7 at 100 lb with 2 left. Stay at 100 and aim for 8.", mood: .side, tone: .settled) {}
    }
    .padding(16)
}
