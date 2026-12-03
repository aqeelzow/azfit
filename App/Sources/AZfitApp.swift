import SwiftUI

@main
struct AZfitApp: App {
    @State private var environment = AppEnvironment.live()
    @Environment(\.scenePhase) private var scenePhase
    @State private var launching = true
    @State private var landing = LaunchLanding()

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView().accessibilityHidden(launching)
                if launching {
                    LaunchView(name: environment.profile.map { $0.name ?? "" }, landing: landing) {
                        withAnimation(.easeOut(duration: 0.35)) { launching = false }
                    }
                    .transition(.opacity)
                }
            }
            .environment(environment)
            .environment(landing)
            .tint(AZColor.accent)
            // A pairing code opened as a link (the Camera app scanned the bridge's QR code).
            .onOpenURL { url in try? environment.bridge.pair(text: url.absoluteString) }
        }
        // Talk to the Mac while the app is open, and a little longer when Div is mid-answer. Away from the app, the
        // bridge finishes what it was asked and runs the Sunday review on its own.
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: environment.becameActive()
            case .background: environment.enteredBackground()
            default: break
            }
        }
    }
}
