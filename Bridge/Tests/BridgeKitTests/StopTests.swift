import AZModel
import AZStore
import AZSync
import Foundation
import Synchronization
import Testing

@testable import BridgeKit

/// A fake CLI that never answers until it's cancelled, like a slow `claude -p`.
final class HangingClaude: ClaudeRunning {
    let started = Mutex(false)
    func run(_ call: ClaudeCall) async throws -> ClaudeReply {
        started.withLock { $0 = true }
        try await Task.sleep(for: .seconds(60))
        return ClaudeReply(
            output: Data(#"{"reply":"late","changes":[],"remember":["late"]}"#.utf8), run: RunInfo(model: "t", durationMs: 1))
    }
}

@Suite struct StopTests {
    private func run(_ script: String, timeout: Duration = .seconds(30)) -> Task<(Int32, Data, Data), any Error> {
        Task {
            try await runJobProcess(
                URL(filePath: "/bin/sh"), arguments: ["-c", script], in: FileManager.default.temporaryDirectory, input: "", timeout: timeout
            )
        }
    }

    private func pid(in file: URL) async throws -> Int32 {
        for _ in 0..<100 {
            if let text = try? String(contentsOf: file, encoding: .utf8),
                let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                return pid
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw CancellationError()
    }

    @Test func cancellingTerminatesARunningCLIProcess() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "azfit-pid-\(UUID().uuidString)")
        let job = run("echo $$ > \(file.path); exec sleep 30")
        let pid = try await pid(in: file)
        job.cancel()
        let started = ContinuousClock.now
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(ContinuousClock.now - started < .seconds(1.5))
        try await Task.sleep(for: .milliseconds(200))
        #expect(kill(pid, 0) == -1)  // gone
    }

    @Test func aProcessThatIgnoresTermIsKilledAfterTwoSeconds() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "azfit-pid-\(UUID().uuidString)")
        let job = run("trap '' TERM; echo $$ > \(file.path); exec sleep 30")
        let pid = try await pid(in: file)
        job.cancel()
        let started = ContinuousClock.now
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(ContinuousClock.now - started > .seconds(1.5) && ContinuousClock.now - started < .seconds(6))
        #expect(kill(pid, 0) == -1)
    }

    @Test func aStoppedChatSavesNothingAndSaysStopped() async throws {
        let phone = try AZStore.inMemory()
        try phone.start(
            Profile(name: "Sam", sex: .male, birthYear: 1996, heightCm: 180, goal: .cut, trainingDays: 4), weightKg: 82,
            today: "2026-11-25")
        let person = try #require(try phone.profile()?.id)
        let claude = HangingClaude()
        let people = PeopleStores(folder: FileManager.default.temporaryDirectory.appending(path: "azfit-people-\(UUID().uuidString)"))
        let jobs = PhoneJobs(
            div: { Div(files: divFiles, claude: claude, toolServer: ["/usr/local/bin/div", "tools"]) }, people: people,
            today: { "2026-11-25" })
        let push = SyncPush(batch: try phone.changes(after: 0), since: 0)
        _ = await jobs.handle(Request(job: .sync(push), person: person))

        let answers = Answers()
        let request = Request(job: .chat(ChatRequest(message: "Shoulder hurts")), person: person)
        let outcome = Task { await answers.outcome(for: request, handle: jobs.handle) }
        while !claude.started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(20)) }
        await answers.cancel(request.id)
        #expect(await outcome.value == .failed("Stopped"))
        let bridge = try people.store(for: person)
        #expect(try bridge.all(DivChange.self).isEmpty)
        #expect(try bridge.all(Memory.self).isEmpty)
        // Asking again with the same ID doesn't bring back an answer for the stopped job.
        #expect(await answers.outcome(for: request, handle: jobs.handle) == .failed("Stopped"))
    }

    @Test func aCancelThatArrivesBeforeItsRequestStillStopsIt() async {
        let answers = Answers()
        let request = Request(job: .chat(ChatRequest(message: "hi")))
        await answers.cancel(request.id)
        let ran = Mutex(false)
        let outcome = await answers.outcome(for: request) { _ in
            ran.withLock { $0 = true }
            return .failed("ran")
        }
        #expect(outcome == .failed("Stopped"))
        #expect(!ran.withLock { $0 })
    }
}
