import AZSync
import Foundation
import Synchronization

/// Runs jobs through the user's own Claude Code (`claude -p`), signed in with their own Claude account (D-007).
/// AZfit never sees or stores the login.
public struct ClaudeCLI: AccountCLI {
    public var account: DivAccount { .claude }
    public var signInArguments: [String] { ["auth", "login"] }
    public let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    /// Finds `claude` on PATH or in the usual install places. A menu bar app started from Finder gets a short PATH,
    /// so the common folders are checked as well.
    public static func locate() throws -> ClaudeCLI {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let dirs = path + ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
        for dir in dirs where FileManager.default.isExecutableFile(atPath: "\(dir)/claude") {
            return ClaudeCLI(executable: URL(filePath: "\(dir)/claude"))
        }
        throw ClaudeError.notInstalled(.claude)
    }

    /// The arguments for a call. Everything that isn't Div's is switched off: no settings, slash commands, saved
    /// sessions, or MCP servers other than ours.
    static func arguments(for call: ClaudeCall, workDir: URL) -> [String] {
        var args = [
            "-p",
            "--model", call.model,
            "--system-prompt", call.systemPrompt,
            "--json-schema", call.schema,
            "--output-format", "json",
            "--tools", call.builtInTools.joined(separator: ","),
            "--setting-sources", "",
            "--strict-mcp-config",
            "--disable-slash-commands",
            "--no-session-persistence",
        ]
        if let effort = call.effort { args += ["--effort", effort] }
        if let mcp = call.mcpConfig { args += ["--mcp-config", mcp.replacing("{workdir}", with: workDir.path)] }
        if !call.allowedTools.isEmpty { args += ["--allowedTools"] + call.allowedTools }
        return args
    }

    public func run(_ call: ClaudeCall) async throws -> ClaudeReply {
        try await withJobDirectory(call) { workDir in
            let (status, stdout, stderr) = try await runJobProcess(
                executable,
                arguments: Self.arguments(for: call, workDir: workDir), in: workDir, input: call.userPrompt, timeout: call.timeout)
            return try Self.parse(stdout: stdout, stderr: stderr, status: status, model: call.model)
        }
    }

    /// Whether Claude Code is signed in (`claude auth status`), for the bridge's menu and the phone.
    public func authStatus() async -> ClaudeStatus {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard
            let (status, stdout, _) = try? await runJobProcess(
                executable, arguments: ["auth", "status"], in: home, input: "", timeout: .seconds(20))
        else {
            return .unknown
        }
        return Self.parseAuthStatus(stdout: stdout, status: status)
    }

    static func parseAuthStatus(stdout: Data, status: Int32) -> ClaudeStatus {
        guard let object = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any], let loggedIn = object["loggedIn"] as? Bool
        else { return status == 0 ? .unknown : .signedOut }
        return loggedIn ? .ready : .signedOut
    }

    /// Claude Code says "Not logged in · Please run /login" when signed out and "Failed to authenticate" when the login expired.
    static func failure(_ message: String) -> ClaudeError {
        let signedOut = ["logged in", "log in", "/login", "failed to authenticate"].contains(
            where: message.localizedCaseInsensitiveContains)
        return signedOut ? .signedOut(.claude, message) : .failed(message)
    }

    /// Reads the `--output-format json` envelope.
    static func parse(stdout: Data, stderr: Data, status: Int32, model: String) throws -> ClaudeReply {
        guard let envelope = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any] else {
            let text = String(decoding: stdout.isEmpty ? stderr : stdout, as: UTF8.self)
            throw status == 0
                ? ClaudeError.badOutput(String(text.prefix(300)))
                : failure("exit \(status): \(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))")
        }
        if envelope["is_error"] as? Bool == true || envelope["subtype"] as? String != "success" {
            let detail = envelope["result"] as? String ?? envelope["subtype"] as? String ?? "unknown error"
            throw failure(detail)
        }
        guard let structured = envelope["structured_output"], !(structured is NSNull) else {
            throw ClaudeError.badOutput("no structured output")
        }
        // Claude Code can make small helper calls on another model; report the one we asked for.
        let models = (envelope["modelUsage"] as? [String: Any])?.keys.sorted() ?? []
        let run = RunInfo(
            model: models.first { $0.contains(model) } ?? models.first ?? model,
            durationMs: envelope["duration_ms"] as? Int ?? 0,
            turns: envelope["num_turns"] as? Int,
            costUsdEquivalent: envelope["total_cost_usd"] as? Double
        )
        return ClaudeReply(output: try JSONSerialization.data(withJSONObject: structured), run: run)
    }
}

/// Reads a pipe to the end on a dispatch thread.
private func readAll(_ handle: FileHandle) async -> Data {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(returning: (try? handle.readToEnd()) ?? Data()) }
    }
}

func withJobDirectory(_ call: ClaudeCall, body: (URL) async throws -> ClaudeReply) async throws -> ClaudeReply {
    // An empty folder, so no CLAUDE.md or project files are picked up. Deleted afterwards with everything in it.
    let workDir = FileManager.default.temporaryDirectory.appending(path: "azfit-job-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: workDir) }

    for (name, data) in call.files {
        guard !name.contains("/"), !name.hasPrefix(".") else { throw ClaudeError.failed("bad file name \"\(name)\"") }
        try data.write(to: workDir.appending(path: name))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: workDir.appending(path: name).path)
    }

    var reply = try await body(workDir)
    for name in call.collect {
        if let data = try? Data(contentsOf: workDir.appending(path: name)) { reply.collected[name] = data }
    }
    return reply
}

func runJobProcess(
    _ executable: URL, arguments: [String], in workDir: URL, input: String, timeout: Duration
) async throws -> (Int32, Data, Data) {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = workDir
    // An API key in the environment would switch Claude Code or Codex to API billing. Remove it so the run always
    // uses the signed-in account.
    var env = ProcessInfo.processInfo.environment
    env["OPENAI_API_KEY"] = nil
    env["CODEX_API_KEY"] = nil
    env["ANTHROPIC_API_KEY"] = nil
    env["ANTHROPIC_AUTH_TOKEN"] = nil
    process.environment = env

    let stdin = Pipe()
    let stdout = Pipe()
    let stderr = Pipe()
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = stderr

    // Set before run() so the exit can't be missed. Not waitUntilExit(): it needs a run loop, which Swift's
    // concurrency threads don't have, so it can wait forever after Claude has exited.
    let (exits, exited) = AsyncStream<Int32>.makeStream(bufferingPolicy: .bufferingNewest(1))
    process.terminationHandler = { finished in
        exited.yield(finished.terminationStatus)
        exited.finish()
    }
    do {
        try process.run()
    } catch {
        throw ClaudeError.failed("couldn't start \(executable.path): \(error.localizedDescription)")
    }
    // The person pressed Stop (the job's task was cancelled): end the process rather than wait for an answer nobody wants.
    return try await withTaskCancellationHandler {
        // Read both pipes while Claude runs, so a full pipe never blocks it. The reads block, so they run on
        // dispatch threads, not Swift's small pool of concurrency threads.
        async let output = readAll(stdout.fileHandleForReading)
        async let errors = readAll(stderr.fileHandleForReading)
        DispatchQueue.global().async {
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        let timedOut = Atomic<Bool>(false)
        let watchdog = Task.detached {
            try await Task.sleep(for: timeout)
            timedOut.store(true, ordering: .relaxed)
            process.terminate()
        }
        defer { watchdog.cancel() }

        var status: Int32 = -1
        for await code in exits { status = code }
        let result = (status, await output, await errors)
        if Task.isCancelled { throw CancellationError() }
        if timedOut.load(ordering: .relaxed) { throw ClaudeError.timedOut(timeout) }
        return result
    } onCancel: {
        stopProcess(process)
    }
}

/// Asks the process to quit (SIGTERM), and kills it if it's still there 2 seconds later.
private func stopProcess(_ process: Process) {
    if process.isRunning { process.terminate() }
    Task.detached {
        try? await Task.sleep(for: .seconds(2))
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
