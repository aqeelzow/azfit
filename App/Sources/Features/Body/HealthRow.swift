import SwiftUI

/// Apple Health for body weight: connect it, or say it's reading from it. On the weigh-in page and Div's page. Nothing
/// when this device has no Health.
struct HealthRow: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let health = environment.health
        if health.isAvailable {
            HStack(spacing: 12) {
                IconTile(systemImage: "heart.fill", size: 40, foreground: AZColor.ink, background: AZColor.fill)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Apple Health").font(.az(16, .bold))
                    Text(Self.note(health)).font(.az(13.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if health.isConnected {
                    PillButton(title: health.isSyncing ? "Reading" : "Sync", style: .fill) { environment.syncHealth(allHistory: true) }
                        .disabled(health.isSyncing)
                } else {
                    PillButton(title: "Connect", style: .dark) { environment.connectHealth() }
                }
            }
            .frame(minHeight: 64)
        }
    }

    static func note(_ health: HealthWeights) -> String {
        if let problem = health.problem { return problem }
        guard health.isConnected else { return "Bring in weigh-ins from a smart scale or other apps" }
        if let added = health.lastAdded {
            return added == 0 ? "Up to date. New weights come in when you open the app" : "Brought in \(added) new"
        }
        return "Weights come in when you open the app"
    }
}

#Preview {
    HealthRow().padding().environment(AppEnvironment.preview())
}
