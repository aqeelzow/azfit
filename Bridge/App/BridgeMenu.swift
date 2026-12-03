import AZSync
import BridgeKit
import SwiftUI

struct BridgeMenu: View {
    @Environment(BridgeModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AZfit Bridge").font(.headline)

            Text("Div runs on").font(.subheadline).foregroundStyle(.secondary)
            ForEach(DivAccount.allCases, id: \.self) { accountRow($0) }
            switch model.status.claude {
            case .signedOut:
                Button("Sign in to \(model.status.account.name)…") { model.signIn() }
            case .notInstalled:
                Button("Install \(model.status.account.toolName)…") { model.openInstallPage() }
            case .ready:
                Button("Sign in again or change account…") { model.signIn() }
            case .unknown:
                EmptyView()
            }

            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text("Phone")
                Spacer(minLength: 8)
                Text(model.phoneSummary).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            if let problem = model.server.problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }

            let paired = model.pairings.filter { $0.phoneName != nil }
            if !paired.isEmpty {
                Divider()
                ForEach(paired) { pairing in
                    HStack {
                        Text(pairing.phoneName ?? "Phone")
                        Spacer()
                        Button("Forget") { model.forget(pairing) }.controlSize(.small)
                    }
                }
            }

            Divider()
            HStack {
                Button("Pair a phone…") {
                    model.showNewCode()
                    openWindow(id: PairView.windowID)
                    NSApp.activate()
                }
                Spacer(minLength: 8)
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 280)
        .task { await model.refreshStatus() }
    }

    /// One account to pick, with a check mark and its status when it's the one in use.
    private func accountRow(_ account: DivAccount) -> some View {
        let isCurrent = account == model.status.account
        return Button {
            model.choose(account)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").opacity(isCurrent ? 1 : 0).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.name)
                    Text(account.models).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isCurrent { Text(model.status.claude.label).foregroundStyle(.secondary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
