#if os(macOS)
    import AtelierDesigner
    import Foundation
    import FoundationModels

    /// Claude through `claude --print`, billed to the signed-in Claude subscription.
    ///
    /// Runs `ATELIER_CLAUDE_PATH` when set, else `~/.local/bin/claude` when it exists (an older copy elsewhere on PATH
    /// may be too old for current models), else `claude` from the login shell's PATH. Each call runs in a fresh empty
    /// directory with Claude Code's own tools, settings, MCP servers and session files stripped, and without the
    /// Anthropic API variables, so it always bills the subscription.
    public struct ClaudeCodeLanguageModel: LanguageModel {
        /// The model ID passed to `--model`, such as `claude-opus-5-5`.
        public var model: String
        public var runner: any SubprocessRunning
        /// The environment the child's is built from, before `environment(base:)` removes what must not reach it.
        public var environment: [String: String]

        public init(
            model: String,
            runner: any SubprocessRunning = SystemSubprocess(),
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) {
            self.model = model
            self.runner = runner
            self.environment = environment
        }

        public var capabilities: LanguageModelCapabilities { CLIGeneration.capabilities }

        public var executorConfiguration: String { model }

        public struct Executor: LanguageModelExecutor {
            public init(configuration: String) throws {}

            public func respond(
                to request: LanguageModelExecutorGenerationRequest,
                model: ClaudeCodeLanguageModel,
                streamingInto channel: LanguageModelExecutorGenerationChannel
            ) async throws {
                try await CLIGeneration.respond(to: request, into: channel, run: model.run)
            }
        }

        /// The command-line arguments for one call. `scratch` is the call's working directory; Claude needs no files
        /// in it, since the schema goes on the command line and images go on stdin.
        public func arguments(for request: CLIRequest, scratch: URL) -> [String] {
            var arguments = [
                "--print", "--verbose", "--model", model,
                "--system-prompt", request.instructions.isEmpty ? "You are a helpful assistant." : request.instructions,
                // Strip Claude Code's own tools, settings, MCP servers and session files from the call.
                "--tools", "", "--setting-sources", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                "--no-session-persistence", "--input-format", "stream-json", "--output-format", "stream-json",
            ]
            if let schema = request.schema {
                arguments += ["--json-schema", StrictSchema.from(schema)]
            }
            if let effort = CLIGeneration.effort(request.reasoning) {
                arguments += ["--effort", effort]
            }
            return arguments
        }

        /// The one `stream-json` user message: the prompt text, then each image as base64 PNG.
        public static func standardInput(for request: CLIRequest) throws -> Data {
            var content: [[String: Any]] = [["type": "text", "text": request.prompt]]
            for image in request.images {
                let png = try CLIGeneration.png(image)
                content.append([
                    "type": "image",
                    "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()],
                ])
            }
            var input = try JSONSerialization.data(
                withJSONObject: ["type": "user", "message": ["role": "user", "content": content]])
            input.append(0x0A)
            return input
        }

        /// The answer and usage from `claude --output-format stream-json` output: the `result` event's structured
        /// output when it is an object or an array, else its text. When `schemaRequested`, a result without structured
        /// output is an error rather than prose passed off as the answer.
        public static func parse(output: Data, schemaRequested: Bool = false) throws -> CLIResult {
            guard let event = jsonEvents(in: output).first(where: { $0["type"] as? String == "result" }) else {
                throw CLIModelError.truncated(String(decoding: output, as: UTF8.self))
            }
            if event["is_error"] as? Bool == true {
                // A `success` result that is an error carries `result` and, for an API error, `api_error_status`; an
                // `error_*` result carries `errors` and no `result`.
                let subtype = event["subtype"] as? String
                let errors = (event["errors"] as? [String])?.joined(separator: "; ")
                let message = event["result"] as? String ?? errors ?? "\(event)"
                let status = event["api_error_status"] as? Int
                let kind: GenerationRecord.Failure.Kind =
                    CLIModelError.mentions(message, CLIModelError.claudeLimitPhrases)
                    ? .limit : CLIModelError.classify(subtype: subtype, message: message, apiStatus: status)
                throw CLIModelError.reported(
                    kind: kind, subtype: subtype, message: status.map { "API status \($0): \(message)" } ?? message)
            }
            let text: String
            // `JSONSerialization` raises an exception Swift cannot catch for a `null`, a string or a number (decision
            // 1673).
            if let structured = event["structured_output"], JSONSerialization.isValidJSONObject(structured) {
                text = String(decoding: try JSONSerialization.data(withJSONObject: structured), as: UTF8.self)
            } else if schemaRequested {
                throw CLIModelError.unparseable(event["result"] as? String ?? "\(event)")
            } else {
                text = event["result"] as? String ?? ""
            }
            let usage = event["usage"] as? [String: Any] ?? [:]
            let cached = usage["cache_read_input_tokens"] as? Int ?? 0
            let input =
                (usage["input_tokens"] as? Int ?? 0) + (usage["cache_creation_input_tokens"] as? Int ?? 0) + cached
            let reasoning = (usage["output_tokens_details"] as? [String: Any])?["thinking_tokens"] as? Int ?? 0
            return CLIResult(
                text: text, inputTokens: input, cachedInputTokens: cached,
                outputTokens: usage["output_tokens"] as? Int ?? 0, reasoningTokens: reasoning)
        }

        /// The `claude` to run.
        static func executable(environment: [String: String]) -> String {
            let home = environment["HOME"].map { URL(filePath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
            return resolveExecutable(
                "claude", preferred: home.appending(path: ".local/bin/claude").path(), environment: environment)
        }

        /// `base` without the variables that would bill the call to an API account instead of the subscription
        /// (`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL`) or make the child act as part of a parent
        /// Claude Code session (`CLAUDECODE`, `CLAUDE_CODE_*`).
        static func environment(base: [String: String]) -> [String: String] {
            base.filter { name, _ in
                !removedVariables.contains(name) && !removedVariablePrefixes.contains { name.hasPrefix($0) }
            }
        }

        /// The variables `environment(base:)` removes by name.
        static let removedVariables = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDECODE"]
        /// The prefixes of the variables `environment(base:)` removes.
        static let removedVariablePrefixes = ["CLAUDE_CODE_"]

        func run(_ request: CLIRequest) async throws -> CLIResult {
            let scratch = try CLIGeneration.makeScratchDirectory(prefix: "atelier-claude")
            defer { try? FileManager.default.removeItem(at: scratch) }
            let environment = Self.environment(base: environment)
            let output = try await runner.run(
                executable: Self.executable(environment: environment),
                arguments: arguments(for: request, scratch: scratch),
                stdin: try Self.standardInput(for: request),
                workingDirectory: scratch,
                environment: environment)
            return try Self.parse(
                output: try checkedOutput(output, terminalEvents: ["result"]), schemaRequested: request.schema != nil)
        }
    }
#endif
