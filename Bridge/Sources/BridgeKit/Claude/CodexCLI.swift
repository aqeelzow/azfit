import AZSync
import Foundation

/// Runs jobs through the user's own Codex (`codex exec`), signed in with their ChatGPT account.
public struct CodexCLI: AccountCLI {
    public var account: DivAccount { .chatGPT }
    public var signInArguments: [String] { ["login"] }
    public let executable: URL
    static let model = "gpt-6.2-astra"

    public static func locate() throws -> Self {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/codex" }
        let candidates =
            paths + [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            ]
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ClaudeError.notInstalled(.chatGPT)
        }
        return Self(executable: URL(filePath: path))
    }

    public func authStatus() async -> ClaudeStatus {
        guard
            let (code, out, err) = try? await runJobProcess(
                executable, arguments: ["login", "status"], in: FileManager.default.homeDirectoryForCurrentUser, input: "",
                timeout: .seconds(20))
        else { return .unknown }
        return code == 0 && String(decoding: out + err, as: UTF8.self).localizedCaseInsensitiveContains("using ChatGPT")
            ? .ready : .signedOut
    }

    public func run(_ call: ClaudeCall) async throws -> ClaudeReply {
        try await withJobDirectory(call) { dir in
            let schema = dir.appending(path: "schema.json")
            try Data(call.schema.utf8).write(to: schema)
            let answer = dir.appending(path: "answer.json")
            func literal<T: Encodable>(_ value: T) throws -> String {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.withoutEscapingSlashes]
                return String(decoding: try encoder.encode(value), as: UTF8.self)
            }
            var args = [
                "exec", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--sandbox", "read-only",
                "--disable", "shell_tool", "--disable", "apps", "--disable", "plugins", "--disable", "hooks",
                "-c", "web_search=\"disabled\"", "-c", "forced_login_method=\"chatgpt\"",
                "-c", "developer_instructions=" + (try literal(call.systemPrompt)),
                "-m", Self.model, "--output-schema", schema.path, "-o", answer.path,
            ]
            if let effort = call.effort { args += ["-c", "model_reasoning_effort=" + (try literal(effort))] }
            if let config = call.mcpConfig {
                struct Server: Decodable {
                    let command: String
                    let args: [String]
                }
                struct Config: Decodable { let mcpServers: [String: Server] }
                let servers = try JSONDecoder().decode(Config.self, from: Data(config.utf8)).mcpServers
                guard let server = servers[Div.toolServerName] else { throw ClaudeError.failed("Div chat tools are missing") }
                args += [
                    "-c", "mcp_servers.div.command=" + (try literal(server.command)),
                    "-c", "mcp_servers.div.args=" + (try literal(server.args.map { $0.replacing("{workdir}", with: dir.path) })),
                    "-c", "mcp_servers.div.required=true",
                    "-c", "mcp_servers.div.default_tools_approval_mode=\"approve\"",
                ]
            }
            if call.builtInTools.contains("Read"), let photo = call.files.keys.first {
                args += ["--image", dir.appending(path: photo).path]
            }
            let start = Date()
            let (code, _, error) = try await runJobProcess(
                executable, arguments: args + ["-"], in: dir, input: call.userPrompt, timeout: call.timeout)
            guard code == 0 else {
                let diagnostic = String(decoding: error, as: UTF8.self).components(separatedBy: .newlines).last {
                    $0.contains("ERROR") || $0.hasPrefix("Error")
                }
                let message = diagnostic ?? "Codex exited with status \(code)"
                throw message.localizedCaseInsensitiveContains("log") ? ClaudeError.signedOut(.chatGPT, message) : .failed(message)
            }
            return ClaudeReply(
                output: try Data(contentsOf: answer),
                run: RunInfo(model: Self.model, durationMs: Int(Date().timeIntervalSince(start) * 1000)))
        }
    }
}
