import AZSync
import Foundation

/// The command line that runs Div on one kind of account: `ClaudeCLI` for Claude, `CodexCLI` for ChatGPT.
/// It owns the login. AZfit never sees or stores it.
public protocol AccountCLI: ClaudeRunning {
    var account: DivAccount { get }
    var executable: URL { get }
    /// The arguments that sign in, or sign in again to change account, through the browser.
    var signInArguments: [String] { get }
    func authStatus() async -> ClaudeStatus
}

extension AccountCLI {
    /// A script for Terminal that signs in.
    public var signInScript: String {
        let command = ([executable.path] + signInArguments).map { "'" + $0.replacing("'", with: #"'\''"#) + "'" }.joined(separator: " ")
        return "#!/bin/zsh\n\(command)\necho\necho 'You can close this window.'\n"
    }
}

/// An account, and whether Div can run on it.
public struct AccountStatus: Sendable, Equatable {
    public var account: DivAccount
    public var claude: ClaudeStatus

    public init(account: DivAccount, claude: ClaudeStatus) {
        self.account = account
        self.claude = claude
    }
}

/// Which account Div runs on: the person's choice, saved on this Mac (D-040). Only the choice is saved, never a login.
/// Ask for `runner()` at the start of each job: a running job keeps its runner, and the next one follows the choice.
/// It never falls back to the other account.
public struct DivAccounts: Sendable {
    public static let defaultsKey = "divAccount"
    /// What Div runs on until the person chooses, and when the saved value isn't one this version knows.
    public static let standard = DivAccount.chatGPT

    private let suiteName: String?
    private let locate: @Sendable (DivAccount) throws -> any AccountCLI

    /// - Parameter suiteName: the UserDefaults suite holding the choice. Nil is the app's own.
    public init(
        suiteName: String? = nil, locate: @escaping @Sendable (DivAccount) throws -> any AccountCLI = { try DivAccounts.locate($0) }
    ) {
        self.suiteName = suiteName
        self.locate = locate
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public var current: DivAccount {
        defaults.string(forKey: Self.defaultsKey).flatMap(DivAccount.init(rawValue:)) ?? Self.standard
    }

    public func choose(_ account: DivAccount) {
        defaults.set(account.rawValue, forKey: Self.defaultsKey)
    }

    /// The chosen account's command line. Throws `ClaudeError.notInstalled` when it's missing.
    public func runner() throws -> any AccountCLI {
        try locate(current)
    }

    /// Checks the chosen account. If the choice changes during the check, it checks the new one, so a slow answer
    /// about the old account never arrives after the switch.
    public func status() async -> AccountStatus {
        while true {
            let account = current
            let status = await (try? locate(account))?.authStatus() ?? .notInstalled
            if account == current { return AccountStatus(account: account, claude: status) }
        }
    }

    /// Finds an account's command line on this Mac.
    public static func locate(_ account: DivAccount) throws -> any AccountCLI {
        switch account {
        case .chatGPT: try CodexCLI.locate()
        case .claude: try ClaudeCLI.locate()
        }
    }
}

extension DivAccount {
    /// The models Div uses on this account, for the menu.
    public var models: String {
        switch self {
        case .chatGPT: "GPT-6.2 Astra"
        case .claude: "Opus, Sonnet and Haiku"
        }
    }

    public var installPage: URL {
        switch self {
        case .chatGPT: URL(string: "https://developers.openai.com/codex/cli/")!
        case .claude: URL(string: "https://claude.com/claude-code")!
        }
    }
}
