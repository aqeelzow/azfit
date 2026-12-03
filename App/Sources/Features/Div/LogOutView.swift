import SwiftUI

/// Logs this phone out in two steps. Back up to the Mac and check that it holds everything; only then is this phone
/// cleared. If the backup can't finish, clearing needs an explicit discard of what isn't on the Mac.
struct LogOutView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    /// Called once this phone is cleared, so the app returns to the welcome page.
    var onLoggedOut: () -> Void
    @State private var problem: String?
    @State private var confirmDiscard = false

    private var state: AppEnvironment.LogOutState { environment.logOut }

    private var summary: AppEnvironment.LogOutSummary? {
        switch state {
        case .ready(let summary), .failed(let summary): summary
        case .idle, .backingUp, .wiping: nil
        }
    }

    private var busy: Bool { state == .backingUp || state == .wiping }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Log out") {
                Button("Cancel") { dismiss() }
                    .font(.az(15, .semibold)).foregroundStyle(AZColor.muted).disabled(busy)
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Back up, then log out").font(.az(22, .heavy)).tracking(-0.44).padding(.top, 16)
                    Text(
                        "AZfit backs up your data to your paired Mac and checks that it arrived. Only then does it clear this phone and return to the welcome page. Your Mac keeps its copy."
                    )
                    .font(.az(14.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                    SectionLabel(text: "What this phone holds").padding(.top, 24)
                    HairlineStack {
                        row("Unsent changes", unsentText)
                        row("Custom foods", summary.map { "\($0.customFoods)" } ?? "Checked when you back up")
                        row("Body scans", summary.map { "\($0.bodyScans), only on this phone" } ?? "Checked when you back up")
                    }
                    .padding(.top, 2)

                    SectionLabel(text: "Backup").padding(.top, 24)
                    Text(statusLine)
                        .font(.az(14.5)).foregroundStyle(summary?.problem == nil ? AZColor.muted : AZColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                    if let problem {
                        Text(problem).font(.az(14)).foregroundStyle(AZColor.ink).padding(.top, 8)
                    }

                    VStack(spacing: 12) {
                        if case .ready = state {
                            PrimaryButton(title: "Log out of AZfit", style: .dark) { logOut(discarding: false) }
                                .disabled(busy)
                        } else {
                            PrimaryButton(title: "Back up to my Mac", style: .dark) { backUp() }.disabled(busy)
                        }
                        if case .failed = state {
                            Button("Log out without backing up", role: .destructive) { confirmDiscard = true }
                                .font(.az(15, .semibold)).disabled(busy)
                        }
                    }
                    .padding(.top, 28)
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .azScreen()
        .confirmationDialog("Log out without backing up?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard and log out", role: .destructive) { logOut(discarding: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(discardMessage)
        }
    }

    private var statusLine: String {
        switch state {
        case .idle: "Not backed up yet. Your Mac keeps its copy, so backing up first is safe."
        case .backingUp: "Backing up to your Mac..."
        case .wiping: "Clearing this phone..."
        case .ready: "Backed up. Your Mac has everything on this phone."
        case .failed: "The backup didn't finish, so nothing has been cleared. Try again once your Mac is reachable."
        }
    }

    private var discardMessage: String {
        let unsent = summary?.unsent ?? 0
        let unsentText = unsent == 0 ? "" : " \(unsent) change\(unsent == 1 ? "" : "s") that never reached your Mac will be lost."
        return "This clears this phone without a backup.\(unsentText) Body scans on this phone are deleted."
    }

    private var unsentText: String {
        guard let summary else { return "Checked when you back up" }
        return summary.unsent == 0 ? "All on your Mac" : "\(summary.unsent) not on your Mac yet"
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: 14) {
            Text(title).font(.az(15.5, .bold))
            Spacer(minLength: 0)
            Text(value).font(.az(14)).foregroundStyle(AZColor.muted).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 52)
    }

    private func backUp() {
        problem = nil
        Task { await environment.prepareLogOut() }
    }

    private func logOut(discarding: Bool) {
        problem = nil
        Task {
            do {
                try await environment.finishLogOut(losingUnsaved: discarding)
                dismiss()
                onLoggedOut()
            } catch {
                problem = "\(error)"
            }
        }
    }
}
