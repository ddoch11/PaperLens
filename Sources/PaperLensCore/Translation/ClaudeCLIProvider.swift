import Foundation

/// Calls the Claude Code CLI: `claude -p --output-format json --json-schema ... --system-prompt ... --tools ""`,
/// with nothing of the user's own setup (`--setting-sources project --strict-mcp-config`).
public struct ClaudeCLIProvider: TranslationProvider {
    public let id = "claude-cli"
    public let displayName = "Claude CLI"
    public var model: String?
    public var executableOverride: String?
    public var timeout: TimeInterval
    /// How long to think before answering: `noEffort` ("Default" in the settings) or a level the model has.
    public var effort: String

    public static let noEffort = "off"

    public init(model: String? = "sonnet", executableOverride: String? = nil, timeout: TimeInterval = 300, effort: String = noEffort) {
        self.model = model
        self.executableOverride = executableOverride
        self.timeout = timeout
        self.effort = effort
    }

    var thinks: Bool { effort != Self.noEffort && !effort.isEmpty }

    public func executable() throws -> URL {
        guard let url = CLILocator.find("claude", override: executableOverride) else { throw TranslationError.cliNotFound("claude") }
        return url
    }

    public func healthCheck() async -> ProviderHealth {
        guard let exe = try? executable() else {
            return ProviderHealth(installed: false, message: L("claude was not found"))
        }
        guard let result = try? await CLIRunner.run(executable: exe, arguments: ["--version"], timeout: 15) else {
            return ProviderHealth(installed: true, executablePath: exe.path, message: L("couldn't read the version"))
        }
        let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProviderHealth(installed: true, executablePath: exe.path, version: version.isEmpty ? nil : version)
    }

    public func completeJSON(instructions: String, input: String, schema: String) async throws -> Any {
        let exe = try executable()
        // No --bare: it skips keychain reads, so subscription (OAuth) auth fails. Instead trim the
        // context: own system prompt, no tools, empty working directory (no CLAUDE.md discovery).
        // No user settings, hooks or MCP servers either, as for questions (`AskAgent`): the text to translate
        // comes from outside, and `--tools ""` turns off the built-in tools only.
        let args = arguments(instructions: instructions, schema: schema)

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("paperlens-claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let result = try await CLIRunner.run(executable: exe, arguments: args, stdin: input,
                                             environment: environment,
                                             workingDirectory: work, timeout: timeout)
        if result.timedOut { throw TranslationError.timeout(timeout) }

        guard result.exitCode == 0 else {
            // The error itself is in the JSON result, when there is one.
            if let answer = ProviderOutputParser.firstJSONObject(in: result.stdout) as? [String: Any], answer["result"] is String {
                throw Self.failure(answer, exitCode: result.exitCode)
            }
            throw CallTrouble.error(Self.firstLine(result.stderr.isEmpty ? result.stdout : result.stderr), exitCode: result.exitCode)
        }
        return try Self.parseObject(stdout: result.stdout)
    }

    func arguments(instructions: String, schema: String) -> [String] {
        var args = ["-p", "--output-format", "json", "--json-schema", schema,
                    "--no-session-persistence", "--tools", "", "--setting-sources", "project", "--strict-mcp-config",
                    "--system-prompt", instructions]
        if let model, !model.isEmpty { args += ["--model", model] }
        if thinks { args += ["--effort", effort] }
        return args
    }

    /// Extended thinking is on by default in the CLI: one 10-paragraph batch spent ~28k thinking tokens (300 s)
    /// for ~3k tokens of translation. Translation does not need it, so without a chosen level it is turned off where the
    /// model allows that. The 5.6 models do not: they think as much as their own default says (checked 2026-12-30).
    var environment: [String: String] { thinks ? [:] : ["MAX_THINKING_TOKENS": "0"] }

    static func parseObject(stdout: String) throws -> Any {
        guard let top = ProviderOutputParser.firstJSONObject(in: stdout) else {
            throw TranslationError.invalidOutput(firstLine(stdout))
        }
        guard let dict = top as? [String: Any] else { return top }
        if let isError = dict["is_error"] as? Bool, isError {
            throw failure(dict)
        }
        if let structured = dict["structured_output"] as? [String: Any] { return structured }
        if dict["type"] as? String == "result" {
            if let text = dict["result"] as? String, let inner = ProviderOutputParser.firstJSONObject(in: text) { return inner }
            throw TranslationError.invalidOutput(L("no structured_output: ") + firstLine(stdout))
        }
        return dict
    }

    static func failure(_ answer: [String: Any], exitCode: Int32 = 1) -> TranslationError {
        CallTrouble.error(firstLine((answer["result"] as? String) ?? "is_error"),
                          status: answer["api_error_status"] as? Int, kind: answer["api_error"] as? String, exitCode: exitCode)
    }

    static func firstLine(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(t.prefix(300))
    }
}
