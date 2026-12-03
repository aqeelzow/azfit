import AZSync
import AppKit
import BridgeKit
import Foundation
import Observation
import os

/// Console.app, subsystem com.azfit.bridge: one line per Div job with its time and API-equivalent price.
nonisolated private let log = Logger(subsystem: "com.azfit.bridge", category: "jobs")

/// What the menu shows, and the server that phones connect to.
@MainActor
@Observable
final class BridgeModel {
    /// The account Div runs on, and whether it's signed in.
    private(set) var status: AccountStatus
    private(set) var server = BridgeServer.Snapshot()
    private(set) var pairings: [PairingStore.Pairing] = []
    /// The code on screen in "Pair a phone", until a phone uses it or the window closes.
    private(set) var code: PairingCode?

    let store = PairingStore.standard()
    let bridgeName = Host.current().localizedName ?? "Mac"
    private let accounts = DivAccounts()
    /// What phones were last told, so they hear only about changes.
    @ObservationIgnored private var announced: AccountStatus?
    @ObservationIgnored private var listener: BridgeServer?

    init() {
        let accounts = accounts
        status = AccountStatus(account: accounts.current, claude: .unknown)
        let jobs = Self.makeJobs(accounts)
        let listener = BridgeServer(
            store: store, bridgeName: bridgeName,
            status: { await accounts.status() },
            handle: { request in await jobs.handle(request) },
            onChange: { [weak self] snapshot in
                Task { @MainActor in self?.serverChanged(snapshot) }
            })
        self.listener = listener
        pairings = store.pairings
        listener.start()
        Task { await refreshStatus() }
        Task { await watchStatus() }
        Task { await runWeeklyReviews() }
    }

    var phoneSummary: String {
        if let phone = server.phones.last { return "\(phone.name), connected" }
        let paired = pairings.filter { $0.phoneName != nil }
        if paired.isEmpty { return "Not paired" }
        return paired.count == 1 ? "\(paired[0].phoneName ?? "Phone"), not connected" : "\(paired.count) paired, not connected"
    }

    func refreshStatus() async {
        let checked = await accounts.status()
        // The choice can change again between the check finishing and this line. That switch runs its own check.
        guard checked.account == accounts.current else { return }
        status = checked
        guard checked != announced else { return }
        announced = checked
        listener?.broadcast(checked)
    }

    /// Runs Div on `account` from the next job on, then checks it and tells the phones. Nothing is signed out, and a job already running finishes where it is.
    func choose(_ account: DivAccount) {
        guard account != status.account else { return }
        accounts.choose(account)
        status = AccountStatus(account: account, claude: .unknown)
        Task { await refreshStatus() }
    }

    func showNewCode() {
        code = store.newCode(
            bridgeName: bridgeName, hosts: HostAddresses.current(), port: server.port ?? BridgeService.preferredPort)
        pairings = store.pairings
        listener?.start()
    }

    func closeCode() {
        code = nil
    }

    func forget(_ pairing: PairingStore.Pairing) {
        store.forget(pairing.id)
        pairings = store.pairings
        listener?.start()
    }

    /// Opens Terminal on the chosen account's own sign-in, which goes through the browser. Also how to change account.
    func signIn() {
        guard let cli = try? accounts.runner() else {
            Task { await refreshStatus() }
            return
        }
        let script = FileManager.default.temporaryDirectory.appending(path: "azfit-\(cli.account.rawValue)-login.command")
        try? Data(cli.signInScript.utf8).write(to: script)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    }

    func openInstallPage() {
        NSWorkspace.shared.open(status.account.installPage)
    }

    private func serverChanged(_ snapshot: BridgeServer.Snapshot) {
        let phoneArrived = snapshot.phones.count > server.phones.count
        server = snapshot
        pairings = store.pairings
        // The code worked: the pairing now has a phone. Close the code so it can't be shown to anyone else.
        if phoneArrived, let code, pairings.contains(where: { $0.id == code.pairingID && $0.phoneName != nil }) { self.code = nil }
    }

    /// The Sunday review: checked at launch and every hour after, so a Mac asleep on Sunday catches up (WeeklyReviews).
    private func runWeeklyReviews() async {
        let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let accounts = accounts
        let reviews = WeeklyReviews(
            div: { Div(files: try DivFiles.locate(), claude: try accounts.runner(), toolServer: [executable, "tools"]) },
            people: .standard(),
            onRun: { name, run in log.info("ran \(name, privacy: .public): \(run.summary, privacy: .public)") })
        while !Task.isCancelled {
            for line in await reviews.runDue() { log.info("weekly review \(line, privacy: .public)") }
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// Checks the account every minute, so a sign-out shows up on the phone without anyone opening the menu.
    private func watchStatus() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            await refreshStatus()
        }
    }

    /// Div for phone jobs, built per job so switching account or installing its tool while the bridge runs just works.
    nonisolated private static func makeJobs(_ accounts: DivAccounts) -> PhoneJobs {
        let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
        return PhoneJobs(
            div: { Div(files: try DivFiles.locate(), claude: try accounts.runner(), toolServer: [executable, "tools"]) },
            people: .standard(),
            onRun: { name, run in log.info("ran \(name, privacy: .public): \(run.summary, privacy: .public)") })
    }
}
