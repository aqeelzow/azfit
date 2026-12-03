import AZModel
import AZSync
import Foundation
import Synchronization
import Testing

@testable import BridgeKit

/// A stand-in for one account's command line.
private struct FakeCLI: AccountCLI {
    var account: DivAccount
    var signIn: ClaudeStatus = .ready
    var duringCheck: @Sendable () -> Void = {}
    var duringRun: @Sendable () -> Void = {}
    var executable: URL { URL(filePath: "/it's here/\(account.rawValue)") }
    var signInArguments: [String] { ["login"] }

    func authStatus() async -> ClaudeStatus {
        duringCheck()
        return signIn
    }

    func run(_ call: ClaudeCall) async throws -> ClaudeReply {
        duringRun()
        let estimate = MealEstimate(
            mealName: account.name, items: [MealItem(name: "Egg", portion: "1", grams: 50, kcal: 70, proteinG: 6, carbsG: 0, fatG: 5)],
            kcalLow: 60, kcalHigh: 90)
        return ClaudeReply(output: try DivJSON.encode(estimate), run: RunInfo(model: account.rawValue, durationMs: 1))
    }
}

@Suite struct DivAccountsTests {
    /// A throwaway UserDefaults suite. Its name is a path in the temporary folder, so nothing lands in ~/Library/Preferences.
    private func withSuite(_ body: (String) async throws -> Void) async rethrows {
        let suite = FileManager.default.temporaryDirectory.appending(path: "azfit-tests-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: suite + ".plist") }
        try await body(suite)
    }

    @Test func defaultsToChatGPTAndSavesTheChoice() async {
        await withSuite { suite in
            let accounts = DivAccounts(suiteName: suite)
            #expect(accounts.current == .chatGPT)
            accounts.choose(.claude)
            #expect(accounts.current == .claude)
            #expect(DivAccounts(suiteName: suite).current == .claude)
            #expect(UserDefaults(suiteName: suite)?.string(forKey: DivAccounts.defaultsKey) == "claude")
            accounts.choose(.chatGPT)
            #expect(DivAccounts(suiteName: suite).current == .chatGPT)
        }
    }

    @Test func anUnknownSavedValueIsTheDefault() async {
        await withSuite { suite in
            UserDefaults(suiteName: suite)?.set("gemini", forKey: DivAccounts.defaultsKey)
            #expect(DivAccounts(suiteName: suite).current == .chatGPT)
            UserDefaults(suiteName: suite)?.set(7, forKey: DivAccounts.defaultsKey)
            #expect(DivAccounts(suiteName: suite).current == .chatGPT)
        }
    }

    /// Switching during a job: that job finishes on its account, and the next one runs on the new one.
    @Test func theNextJobRunsOnThePickedAccount() async {
        await withSuite { suite in
            let accounts = DivAccounts(suiteName: suite) { account in
                FakeCLI(account: account, duringRun: { DivAccounts(suiteName: suite).choose(.claude) })
            }
            let ran = Mutex<[String]>([])
            let jobs = PhoneJobs(
                div: { Div(files: divFiles, claude: try accounts.runner()) },
                people: PeopleStores(folder: FileManager.default.temporaryDirectory),
                onRun: { _, run in ran.withLock { $0.append(run.model) } })
            for _ in 1...2 { _ = await jobs.handle(Request(job: .estimateMeal(MealPhotoRequest(photo: Data([1]), mediaType: .jpeg)))) }
            #expect(ran.withLock { $0 } == ["chatgpt", "claude"])
        }
    }

    @Test func aMissingAccountIsReportedAndNeverReplaced() async {
        await withSuite { suite in
            let accounts = DivAccounts(suiteName: suite) { account in
                guard account == .chatGPT else { throw ClaudeError.notInstalled(account) }
                return FakeCLI(account: account)
            }
            accounts.choose(.claude)
            #expect(throws: ClaudeError.self) { try accounts.runner() }
            #expect(await accounts.status() == AccountStatus(account: .claude, claude: .notInstalled))
            let jobs = PhoneJobs(
                div: { Div(files: divFiles, claude: try accounts.runner()) },
                people: PeopleStores(folder: FileManager.default.temporaryDirectory))
            let outcome = await jobs.handle(Request(job: .estimateMeal(MealPhotoRequest(photo: Data([1]), mediaType: .jpeg))))
            #expect(outcome == .failed("Claude Code isn't installed on your Mac."))
            #expect(accounts.current == .claude)
        }
    }

    @Test func aSwitchDuringTheCheckReportsTheNewAccount() async {
        await withSuite { suite in
            let accounts = DivAccounts(suiteName: suite) { account in
                FakeCLI(
                    account: account, signIn: account == .claude ? .signedOut : .ready,
                    duringCheck: { DivAccounts(suiteName: suite).choose(.claude) })
            }
            #expect(await accounts.status() == AccountStatus(account: .claude, claude: .signedOut))
        }
    }

    @Test func signInUsesEachToolsOwnCommand() {
        let tool = URL(filePath: "/usr/local/bin/tool")
        #expect(ClaudeCLI(executable: tool).signInScript.contains("'/usr/local/bin/tool' 'auth' 'login'\n"))
        #expect(CodexCLI(executable: tool).signInScript.contains("'/usr/local/bin/tool' 'login'\n"))
        #expect(FakeCLI(account: .claude).signInScript.contains(#"'/it'\''s here/claude' 'login'"#))
    }

    @Test func aSignedOutRunNamesItsAccount() {
        let failure = ClaudeCLI.failure("Not logged in · Please run /login")
        #expect(PhoneJobs.describe(failure) == "Claude is signed out on your Mac. Sign in from the AZfit Bridge menu.")
        let chatGPT = ClaudeError.signedOut(.chatGPT, "Not logged in")
        #expect(PhoneJobs.describe(chatGPT) == "ChatGPT is signed out on your Mac. Sign in from the AZfit Bridge menu.")
        #expect(PhoneJobs.describe(ClaudeCLI.failure("Overloaded")) == "Div couldn't answer that time. Try again.")
    }
}
