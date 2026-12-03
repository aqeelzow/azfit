import AZMath
import AZModel
import SwiftUI

/// The body scan: prop the phone up, stand 2 m back, and turn once while the screen and a voice say what to do. The
/// camera sees the body and nothing else is measured, so it ends in a model to look at, not numbers (D-042).
/// Always dark. Design: design/source/src/Scan.html
struct BodyScanView: View {
    @Environment(Router.self) private var router
    @AppStorage("scanIntroSeen") private var introSeen = false
    @AppStorage("scanVoice") private var voiceOn = true
    @State private var session = ScanSession()
    @State private var showsIntro = true

    var body: some View {
        ZStack {
            AZColor.Camera.shade.ignoresSafeArea()
            if showsIntro {
                intro
            } else {
                capture
            }
        }
        .foregroundStyle(AZColor.ink)
        .modifier(ScanShield())
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!showsIntro)
        .task {
            session.voice.turn(on: voiceOn)
            guard ScanCamera.isAvailable, introSeen else { return }
            await begin()
        }
        .onChange(of: voiceOn) { session.voice.turn(on: voiceOn) }
        .onChange(of: session.phase) { _, phase in
            if case .saved(let id) = phase { router.dismissCover(thenPush: .scan(id)) }
        }
        .onDisappear { session.end() }
    }

    private func begin() async {
        introSeen = true
        showsIntro = false
        await session.start()
    }

    // MARK: Before

    private var intro: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBar(title: "Body Scan") {
                IconButton(systemImage: "xmark", label: "Close") { router.dismissCover() }
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("One Slow Turn").font(AZFont.h1).tracking(-0.75)
                    Text("You get a model of your body to turn around and compare between dates. It shows change, it doesn't measure it.")
                        .font(.az(15.5)).foregroundStyle(AZColor.muted).padding(.top, 6)
                    HairlineStack {
                        step("iphone", "Prop your phone upright at hip height, screen facing you.")
                        step("arrow.left.and.right", "Stand about 2 m back, alone, with light on you.")
                        step("figure.stand", "Wear something fitted, and the same each time. Hold your arms a little away from your sides.")
                        step("arrow.clockwise", "After the countdown, turn slowly to your right, about half a minute all the way round.")
                    }
                    .padding(.top, 20)
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "lock").font(.system(size: 17, weight: .semibold)).frame(width: 24)
                        Text(
                            "Your scans stay on this iPhone only: they're encrypted while it's locked, and never go to your photo library, iCloud, backups, your Mac or Div."
                        )
                        .font(.az(15, .semibold))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AZColor.fill, in: .rect(cornerRadius: 24, style: .continuous))
                    .padding(.top, 20)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.top, 20)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            Group {
                if ScanCamera.isAvailable {
                    PrimaryButton(title: "Start") { Task { await begin() } }
                } else {
                    VStack(spacing: 10) {
                        Text("Scanning needs a real iPhone. There's no camera here.")
                            .font(.az(15, .semibold)).foregroundStyle(AZColor.muted).multilineTextAlignment(.center)
                        #if DEBUG && targetEnvironment(simulator)
                        sampleButtons
                        #endif
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, AZSpacing.gutter)
            .padding(.bottom, 8)
        }
    }

    private func step(_ systemImage: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage).font(.system(size: 18, weight: .semibold)).foregroundStyle(AZColor.divInk).frame(width: 28)
            Text(text).font(.az(15.5)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
    }

    #if DEBUG && targetEnvironment(simulator)
    @State private var isLoadingSamples = false

    private var sampleButtons: some View {
        HStack(spacing: 10) {
            PrimaryButton(title: isLoadingSamples ? "Loading" : "Two Samples", style: .soft) {
                isLoadingSamples = true
                Task {
                    let id = await ScanSamples.load()
                    isLoadingSamples = false
                    if let id { router.dismissCover(thenPush: .scan(id)) }
                }
            }
            .disabled(isLoadingSamples)
            PrimaryButton(title: "Sample Turn", style: .soft) {
                showsIntro = false
                session.playSample()
            }
        }
    }
    #endif

    // MARK: Scanning

    private var capture: some View {
        VStack(spacing: 0) {
            TopBar {
                IconButton(systemImage: "xmark", label: "Cancel Scan") {
                    router.dismissCover()
                }
            } center: {
                EmptyView()
            } trailing: {
                HStack(spacing: 8) {
                    IconButton(systemImage: "questionmark", label: "How It Works") {
                        session.pause()
                        showsIntro = true
                    }
                    IconButton(
                        systemImage: "arrow.triangle.2.circlepath.camera",
                        label: session.camera == .front ? "Use the Back Camera" : "Use the Front Camera"
                    ) {
                        Task { await session.switchCamera() }
                    }
                    .disabled(!canSwitch)
                    .opacity(canSwitch ? 1 : 0.4)
                }
                .opacity(isLive ? 1 : 0)
                .disabled(!isLive)
            }
            bottom
        }
    }

    private var canSwitch: Bool {
        if case .framing = session.phase { return session.samplePicture == nil }
        return false
    }

    /// The whole picture the camera keeps, uncropped, so being in it means being in the scan.
    private var viewfinder: some View {
        ZStack {
            if let sample = session.samplePicture {
                Image(uiImage: sample).resizable().scaleEffect(x: -1)
            } else if session.phase != .starting {
                BodyScanPreview(session: session.source.session, camera: session.camera).id(session.camera)
            }
            if case .framing(.counting(let count)) = session.phase {
                Text("\(count)").font(.az(220, .heavy)).foregroundStyle(.white).shadow(color: AZColor.Camera.shade, radius: 12)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy(duration: 0.2), value: count)
            }
        }
        .aspectRatio(9 / 16, contentMode: .fit)
        .background(AZColor.Camera.card)
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(isInPlace ? AZColor.accent : AZColor.track, lineWidth: 4)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private var isInPlace: Bool {
        switch session.phase {
        case .framing(.waiting(let issue)): issue == nil
        case .framing: true
        case .turning(let turning): turning.issue == nil
        default: false
        }
    }

    @ViewBuilder
    private var bottom: some View {
        if case .blocked(let problem) = session.phase {
            blocked(problem)
            Spacer(minLength: 0)
        } else {
            let words = session.words
            switch session.phase {
            case .processing, .failed, .saved: Spacer(minLength: 0)
            default: viewfinder.padding(.top, 12)
            }
            VStack(spacing: 2) {
                Text(isCounting ? "Hold Still" : words.title).font(.az(52, .heavy)).tracking(-1.4).lineLimit(isLive ? 1 : 3)
                Text(words.detail).font(.az(22, .semibold)).foregroundStyle(AZColor.ink.opacity(0.8)).lineLimit(isLive ? 2 : 5)
            }
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity)
            .frame(height: isLive ? 124 : nil)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .accessibilityElement(children: .combine)

            switch session.phase {
            case .processing(let done):
                MeterBar(value: done, color: AZColor.accent, height: 8)
                    .padding(.horizontal, 32).padding(.top, 28)
                    .accessibilityLabel("\(Int(done * 100)) percent done")
                Text("Keep AZfit open. This takes a few seconds.").font(.az(15)).foregroundStyle(AZColor.muted).padding(.top, 12)
                Spacer(minLength: 0)
            case .failed(_, _, let canSaveAgain):
                VStack(spacing: 10) {
                    if canSaveAgain { PrimaryButton(title: "Save Again") { session.save() } }
                    if session.samplePicture == nil {
                        PrimaryButton(title: "Start Over", style: canSaveAgain ? .soft : .dark) { Task { await session.start() } }
                    }
                }
                .padding(.horizontal, AZSpacing.gutter).padding(.top, 28)
                Spacer(minLength: 0)
            default:
                sides.padding(.horizontal, AZSpacing.gutter).padding(.top, 8)
                voiceRow.padding(.top, 14)
            }
        }
    }

    private var isCounting: Bool {
        if case .framing(.counting) = session.phase { return true }
        return false
    }

    /// While the camera shows, the words keep one height so the picture doesn't move.
    private var isLive: Bool {
        switch session.phase {
        case .processing, .failed, .saved: false
        default: true
        }
    }

    /// How much of each side the camera has caught.
    private var sides: some View {
        let turning: ScanRecorder.Turning? = if case .turning(let turning) = session.phase { turning } else { nil }
        return HStack(spacing: 10) {
            ForEach(Array(ScanSide.allCases.enumerated()), id: \.element) { index, side in
                let fill = turning?.fills[index] ?? 0
                VStack(alignment: .leading, spacing: 8) {
                    MeterBar(value: fill, color: fill >= 1 ? AZColor.ink : AZColor.accent, height: 8)
                    Text(side.name).font(.az(17, .bold)).foregroundStyle(turning?.side == side ? AZColor.ink : AZColor.muted)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(side.name), \(Int(fill * 100)) percent")
            }
        }
    }

    private var voiceRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Voice").font(.az(15, .bold))
                Text(session.camera == .front ? "Says each step out loud" : "Keep it on: you can't see the screen")
                    .font(.az(13)).foregroundStyle(AZColor.muted)
            }
            Spacer(minLength: 0)
            SquareToggle(isOn: $voiceOn, label: "Voice Guidance")
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(AZColor.Camera.card, in: .rect(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// No camera: why, and what to do.
    private func blocked(_ problem: ScanCamera.Problem) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "camera").font(.system(size: 28, weight: .semibold)).foregroundStyle(AZColor.muted)
            Text(problem == .denied ? "Camera access is off" : "The camera isn't available").font(.az(22, .heavy))
            Text(
                problem == .denied
                    ? "A scan needs it. The pictures stay on this iPhone."
                    : "Another app may be using it. Close it and try again."
            )
            .font(.az(15)).foregroundStyle(AZColor.muted).multilineTextAlignment(.center)
            if problem == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url)
                    .font(.az(14, .bold)).foregroundStyle(AZColor.buttonInk)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(AZColor.button, in: .capsule)
                    .padding(.top, 8)
            } else {
                PillButton(title: "Try Again", style: .dark) { Task { await session.start() } }.padding(.top, 8)
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
    }
}

/// Hides a screen showing scans when the app isn't in front, so they're not in the app switcher's picture of it.
struct ScanShield: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.opacity(scenePhase == .active ? 1 : 0)
    }
}

#Preview {
    BodyScanView().environment(Router()).preferredColorScheme(.dark)
}
