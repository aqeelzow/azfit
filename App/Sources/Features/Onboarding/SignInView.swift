import AZModel
import AZSync
import SwiftUI

/// "I already have an account": your account lives on your Mac, where AZfit Bridge keeps a copy of everything.
/// Pair with it, pick yourself, and your profile, plan, targets and logs come back to this phone.
struct SignInView: View {
    var onSignedIn: () -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var people: [PersonSummary]?
    @State private var restoring: UUID?
    @State private var problem: String?

    private var bridge: BridgeConnection { environment.bridge }

    private var isConnected: Bool {
        if case .connected = bridge.state { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TopBar(title: "Sign In") {
                BackButton()
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Your account lives on your Mac. AZfit Bridge keeps a copy of everything, so pairing brings it back.")
                        .font(.az(15.5)).foregroundStyle(AZColor.muted).fixedSize(horizontal: false, vertical: true)
                    if bridge.code == nil || !isConnected {
                        MacPairingPanel()
                    } else if let people {
                        if people.isEmpty {
                            Text("There's no one on this Mac yet. Go back and start fresh instead.")
                                .font(.az(15)).foregroundStyle(AZColor.muted)
                        } else {
                            SectionLabel(text: "Who's Signing In?")
                            HairlineStack {
                                ForEach(people) { person in row(person) }
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                    }
                    if let problem {
                        Text(problem).font(.az(14)).foregroundStyle(AZColor.lagging).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, AZSpacing.gutter)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            // Only a long list of people, or very large text, scrolls.
            .scrollBounceBehavior(.basedOnSize)
        }
        .azScreen()
        .navigationBarBackButtonHidden()
        .task(id: isConnected) { if isConnected { await load() } }
    }

    private func row(_ person: PersonSummary) -> some View {
        Button {
            Task { await signIn(person.id) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name ?? "\(Self.goal(person.goal)), \(person.trainingDays) Days a Week").font(.az(16.5, .bold))
                    Text(Self.detail(person)).font(.az(13.5)).foregroundStyle(AZColor.muted)
                }
                Spacer(minLength: 8)
                if restoring == person.id {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AZColor.faint)
                }
            }
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(restoring != nil)
    }

    private func load() async {
        problem = nil
        do {
            people = try await bridge.people()
        } catch {
            problem = "Couldn't list the accounts on your Mac: \(error)"
        }
    }

    private func signIn(_ person: UUID) async {
        restoring = person
        defer { restoring = nil }
        do {
            try await bridge.restore(person)
            environment.changed()
            onSignedIn()
        } catch {
            problem = "Couldn't bring your account over: \(error)"
        }
    }

    private static func goal(_ goal: Goal) -> String {
        switch goal {
        case .cut: "Cutting"
        case .build: "Building"
        case .recomp: "Recomp"
        }
    }

    /// "Cutting · 5 days · last active Thursday, Nov 26"
    private static func detail(_ p: PersonSummary) -> String {
        let active = p.lastActive.map { "last active \(AppEnvironment.caption($0))" } ?? "joined \(AppEnvironment.caption(p.joined))"
        return p.name == nil ? active : "\(goal(p.goal)) · \(p.trainingDays) days · \(active)"
    }
}
