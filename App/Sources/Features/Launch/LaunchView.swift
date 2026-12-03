import SwiftUI

/// Where Div goes when the opening ends. The avatar that takes over reports its place and stays hidden until then.
@Observable final class LaunchLanding {
    var frame: CGRect?
    var isWaiting = true
}

extension View {
    /// Marks a `DivAvatar` as the place Div lands when the app opens.
    func launchLanding(_ landing: LaunchLanding?) -> some View {
        opacity(landing?.isWaiting == true ? 0 : 1)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                // The opening has ended by the time the page can scroll or slide away.
                if landing?.isWaiting == true { landing?.frame = $0 }
            }
    }
}

/// Opening the app (D-039): the accent colour grows from the middle until it fills the screen, Div comes up from the
/// bottom edge and says one line, then the speech bubble grows into the app. On first run Div moves to the avatar on the
/// welcome page and stays there. A tap skips it.
struct LaunchView: View {
    /// The person's name once they have a plan. Nil on first run.
    var name: String?
    var landing: LaunchLanding?
    var onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filled = false
    @State private var sheen = false
    @State private var divUp = false
    @State private var mood = DivAvatar.Mood.curious
    @State private var said = false
    @State private var opening = false
    /// Set once Div sets off for the avatar's place.
    @State private var target: CGRect?
    @State private var finished = false

    private let figureWidth: CGFloat = 270

    private var line: String {
        guard let name else { return "Hi, I'm Div. Let's get to work." }
        return name.isEmpty ? "Good to see you. Let's go." : "Good to see you, \(name)."
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .bottom) {
                AZColor.background.opacity(baseOpacity)

                // Big enough that its rounded corners land outside the screen.
                let side = size.height * 1.6
                RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
                    .fill(AZColor.accent)
                    .frame(width: side, height: side)
                    .scaleEffect(filled ? 1 : 0.0001)
                    // The bubble covers the colour by now, so it goes at once instead of showing through the fade.
                    .animation(nil) { $0.opacity(baseOpacity) }
                    .position(x: size.width / 2, y: size.height / 2)

                Rectangle()
                    .fill(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: size.width, height: size.height * 1.6)
                    .rotationEffect(.degrees(-20))
                    .position(x: size.width * (sheen ? 1.25 : 2.4), y: size.height / 2)
                    .animation(nil) { $0.opacity(baseOpacity) }

                div(in: size).zIndex(1)

                bubble(coverScale: size.height / 20)
                    .padding(.horizontal, 24)
                    .padding(.bottom, DivFigure.height(width: figureWidth) - 6)
                    .opacity(baseOpacity)
                    // With nowhere to land, the bubble grows over Div too.
                    .zIndex(landing?.frame == nil ? 2 : 0)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .contentShape(.rect)
        .onTapGesture { finish() }
        .task { await play() }
    }

    /// Everything but Div fades once Div sets off, showing the page underneath.
    private var baseOpacity: Double { target == nil ? 1 : 0 }

    /// Div at the bottom edge, or drawn exactly as `DivAvatar` draws it at `target`. When Div has a place to land, the
    /// purple around Div closes into a big avatar square as the bubble grows, then that square shrinks into place.
    private func div(in size: CGSize) -> some View {
        let lands = landing?.frame != nil
        let height = DivFigure.height(width: figureWidth)
        let restingX = (size.width - figureWidth) / 2
        // Sits a little below the edge, so the bounce never shows the body's bottom.
        let restingY = size.height - height + 24
        // `DivAvatar` draws the body at 0.84, moved by (-4, 20), in a 100-unit square.
        let bigUnit = figureWidth / 120 / 0.84
        let bigSquare = CGRect(
            x: restingX + (4 + 16 * 0.84) * bigUnit, y: restingY - 20 * bigUnit, width: 100 * bigUnit, height: 100 * bigUnit)
        let around = CGRect(x: 0, y: restingY - 8, width: size.width, height: height)
        let window = opening ? bigSquare : around
        // Div and the square travel as one piece, so nothing shifts inside the square on the way.
        let scale = (target?.width ?? bigSquare.width) / bigSquare.width
        let move = target.map { CGSize(width: $0.minX - bigSquare.minX * scale, height: $0.minY - bigSquare.minY * scale) } ?? .zero
        let radius = opening ? window.width * 0.3 : 0
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(AZColor.accent)
                .frame(width: window.width, height: window.height)
                .offset(x: window.minX, y: window.minY)
                .animation(.easeOut(duration: 0.08)) { $0.opacity(lands && opening ? 1 : 0) }
            DivFigure(width: figureWidth, mood: mood)
                .offset(x: restingX, y: divUp ? restingY : size.height + 20)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .mask(alignment: .topLeading) {
            if lands {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .frame(width: window.width, height: window.height)
                    .offset(x: window.minX, y: window.minY)
            } else {
                Rectangle()
            }
        }
        .scaleEffect(scale, anchor: .topLeading)
        .offset(move)
    }

    private func bubble(coverScale: CGFloat) -> some View {
        Text(line)
            .font(.az(21, .heavy))
            .foregroundStyle(AZColor.ink)
            .multilineTextAlignment(.center)
            .opacity(opening ? 0 : 1)
            .animation(.easeOut(duration: 0.12), value: opening)
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(AZColor.background)
                        .frame(width: 20, height: 20)
                        .rotationEffect(.degrees(45))
                        .offset(y: 7)
                    RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AZColor.background)
                }
                .scaleEffect(opening ? coverScale : 1)
            }
            .scaleEffect(said ? 1 : 0.4, anchor: .bottom)
            .opacity(said ? 1 : 0)
    }

    private func play() async {
        if reduceMotion {
            (filled, divUp, said) = (true, true, true)
            guard await pause(1400) else { return }
            return finish()
        }
        // One frame of the plain background first, so the growth starts from nothing.
        guard await pause(80) else { return }
        withAnimation(.easeIn(duration: 0.55)) { filled = true }
        guard await pause(520) else { return }
        withAnimation(.easeOut(duration: 0.6)) { sheen = true }
        withAnimation(.spring(duration: 0.6, bounce: 0.3)) { divUp = true }
        guard await pause(420) else { return }
        mood = .proud
        withAnimation(.spring(duration: 0.4, bounce: 0.3)) { said = true }
        guard await pause(1350) else { return }
        withAnimation(.easeIn(duration: 0.4)) { opening = true }
        guard await pause(400) else { return }
        if let frame = landing?.frame {
            mood = .curious
            withAnimation(.smooth(duration: 0.65)) { target = frame }
            guard await pause(680) else { return }
        }
        finish()
    }

    /// False when the view went away meanwhile.
    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled && !finished
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        landing?.isWaiting = false
        onFinished()
    }
}

#Preview {
    LaunchView(name: nil) {}
}
