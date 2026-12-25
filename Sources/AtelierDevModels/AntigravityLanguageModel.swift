#if os(macOS)
    import AtelierDesigner
    import Foundation
    import FoundationModels

    /// Google's Gemini models through Antigravity's CLI, `agy`, in print mode, billed to the signed-in Google plan.
    ///
    /// Runs `ATELIER_AGY_PATH` when set, else `agy` from the login shell's PATH. Each call runs in a fresh directory
    /// that holds only a custom agent and the schema. The agent (`.agents/agents/atelier-answer.md`) carries the
    /// instructions as its prompt and opts out of the default prompt sections and every built-in tool but `finish`,
    /// which ends a turn and carries a schema's answer (decision 715). The session's settings deny every command, file
    /// read and write, URL read and MCP tool, ask before any other tool (which print mode refuses), and turn the
    /// terminal sandbox on. The Google API variables are removed, so the call always bills the plan. `agy`'s print mode
    /// takes text alone, so the model does not take images (decision 712).
    public struct AntigravityLanguageModel: LanguageModel {
        /// The model ID passed to `--model`, such as `gemini-4-neon-high`.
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

        /// Guided generation and reasoning, without vision: `agy`'s stream input takes only text blocks.
        public var capabilities: LanguageModelCapabilities {
            LanguageModelCapabilities([.guidedGeneration, .reasoning])
        }

        public var executorConfiguration: String { model }

        public struct Executor: LanguageModelExecutor {
            public init(configuration: String) throws {}

            public func respond(
                to request: LanguageModelExecutorGenerationRequest,
                model: AntigravityLanguageModel,
                streamingInto channel: LanguageModelExecutorGenerationChannel
            ) async throws {
                try await CLIGeneration.respond(to: request, into: channel, run: model.run)
            }
        }

        /// The custom agent each call runs as, defined in the call's own directory.
        static let agentName = "atelier-answer"

        /// The session's settings, never saved: the default agent mode (Auto mode would have a second agent review
        /// commands), strict tool permission, no access outside the workspace, the terminal sandbox, and a deny rule
        /// for every kind of resource a tool can reach.
        static let settings =
            #"{"agentMode":"","allowNonWorkspaceAccess":false,"enableTerminalSandbox":true,"#
            + #""permissions":{"deny":["command(*)","read_file(*)","write_file(*)","read_url(*)","mcp(*)"]},"#
            + #""toolPermission":"strict"}"#

        /// The effort suffixes `agy`'s model IDs end with, as `agy models` lists them (`gemini-4-neon-high`).
        static let effortSuffixes = ["none", "low", "medium", "high", "xhigh", "max"]

        /// The command-line arguments for one call. They name files in `scratch` that `writeFiles(for:into:)` writes
        /// before the call runs. The prompt goes on stdin as one `stream-json` message, which also puts `agy` in print
        /// mode, so `--print` (which takes the prompt as its value) is not given.
        public func arguments(for request: CLIRequest, scratch: URL) -> [String] {
            let effort = CLIGeneration.effort(request.reasoning)
            var arguments = [
                "--input-format", "stream-json", "--output-format", "stream-json",
                "--model", effort == nil ? model : Self.withoutEffort(model),
                "--agent", Self.agentName, "--sandbox", "--disable-slash-commands", "--settings", Self.settings,
            ]
            if request.schema != nil {
                arguments += ["--json-schema", scratch.appending(path: "schema.json").path()]
            }
            if let effort {
                arguments += ["--effort", effort]
            }
            return arguments
        }

        /// `model` without an effort suffix, since `agy` refuses a model ID whose effort differs from `--effort`.
        static func withoutEffort(_ model: String) -> String {
            for suffix in effortSuffixes where model.hasSuffix("-\(suffix)") {
                return String(model.dropLast(suffix.count + 1))
            }
            return model
        }

        /// The custom agent's file: front matter that opts out of the default prompt sections, skills, rules,
        /// subagents, plugins and every built-in tool but `finish`, then the instructions as its prompt. `agy` ends a
        /// turn, and returns a `--json-schema` answer, through `finish`; an agent without it is reminded to call it
        /// turn after turn (decision 715). `finish` reads and writes nothing. With a schema, the prompt ends with it, since
        /// Gemini answered `finish` in a shape of its own when only the tool carried it (decision 728).
        static func agentDefinition(instructions: String, schema: String? = nil) -> String {
            var prompt = instructions.isEmpty ? "You are a helpful assistant." : instructions
            if let schema {
                prompt += """


                    Answer by calling `finish` once with arguments that match this JSON Schema, using exactly its \
                    property names and shape:

                    ```json
                    \(schema)
                    ```
                    """
            }
            return """
                ---
                name: \(agentName)
                description: Answers one prompt from its instructions, then finishes.
                excludeDefaultComponents: true
                tools: [finish]
                skills: []
                rules: []
                agents: []
                plugins: []
                ---
                \(prompt)

                """
        }

        /// Writes the files `arguments(for:scratch:)` names into `scratch`.
        static func writeFiles(for request: CLIRequest, into scratch: URL) throws {
            let agents = scratch.appending(path: ".agents/agents")
            try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
            // A lenient schema, which `finish` cannot refuse for a missing or null field: each refusal costs a whole
            // turn (decision 718). `completed(_:schema:)` fills the answer in afterward.
            let schema = request.schema.map(LenientSchema.lenient)
            try Data(agentDefinition(instructions: request.instructions, schema: schema).utf8)
                .write(to: agents.appending(path: "\(agentName).md"))
            if let schema {
                try Data(schema.utf8).write(to: scratch.appending(path: "schema.json"))
            }
        }

        /// The one `stream-json` message: the prompt as text.
        public static func standardInput(for request: CLIRequest) throws -> Data {
            var input = try JSONSerialization.data(
                withJSONObject: ["event": "user", "message": ["content": request.prompt]])
            input.append(0x0A)
            return input
        }

        /// The answer and usage from `agy --output-format stream-json` output: the `result` event's structured output
        /// when it is an object or an array, else its response. When `schemaRequested`, a response that is not a JSON
        /// object is the model's unparseable answer. A result whose status is not `SUCCESS`, or that names a
        /// `finished_reason` (a turn cut short), fails the call, classified by its error and by the `AGY_ERROR` line on
        /// `stderr`.
        public static func parse(output: Data, stderr: String = "", schemaRequested: Bool = false) throws -> CLIResult {
            guard
                let result = jsonEvents(in: output).last(where: { $0["event"] as? String == "result" })?["result"]
                    as? [String: Any]
            else { throw CLIModelError.truncated(String(decoding: output, as: UTF8.self)) }
            let finishedReason = result["finished_reason"] as? String
            guard result["status"] as? String == "SUCCESS", finishedReason == nil else {
                let error = (result["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                throw reported(
                    message: error ?? finishedReason.map { "the turn ended early: \($0)" } ?? "\(result)",
                    stderr: stderr)
            }
            let response = result["response"] as? String ?? ""
            let text: String
            // `JSONSerialization` raises an exception Swift cannot catch for a `null`, a string or a number (decision
            // 1673).
            if let structured = result["structured_output"], JSONSerialization.isValidJSONObject(structured) {
                text = String(decoding: try JSONSerialization.data(withJSONObject: structured), as: UTF8.self)
            } else if schemaRequested {
                let trimmed = withoutCodeFence(response)
                guard (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) is [String: Any] else {
                    throw CLIModelError.unparseable(response)
                }
                text = trimmed
            } else {
                text = response
            }
            // `agy`'s `input_tokens` leaves out the cached tokens, which `cache_read_tokens` counts (decision 716).
            let usage = result["usage"] as? [String: Any] ?? [:]
            let cached = usage["cache_read_tokens"] as? Int ?? 0
            return CLIResult(
                text: text, inputTokens: (usage["input_tokens"] as? Int ?? 0) + cached, cachedInputTokens: cached,
                outputTokens: usage["output_tokens"] as? Int ?? 0,
                reasoningTokens: usage["thinking_tokens"] as? Int ?? 0)
        }

        /// `text` trimmed, and without the Markdown code fence around it when it has one, as a model may add.
        static func withoutCodeFence(_ text: String) -> String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("```"), trimmed.hasSuffix("```"), let firstNewline = trimmed.firstIndex(of: "\n")
            else { return trimmed }
            return trimmed[trimmed.index(after: firstNewline)...].dropLast(3)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// A failed result as an error: a usage limit when its message or `stderr` says so, else classified by the
        /// message and the HTTP status of the `AGY_ERROR` line.
        private static func reported(message: String, stderr: String) -> CLIModelError {
            if CLIModelError.mentions(message, CLIModelError.agyLimitPhrases)
                || CLIModelError.mentions(stderr, CLIModelError.agyLimitPhrases)
            {
                return .reported(kind: .limit, subtype: nil, message: message)
            }
            let status = errorLine(in: stderr)?["http_status"] as? Int
            return .reported(
                kind: CLIModelError.classify(subtype: nil, message: message, apiStatus: status), subtype: nil,
                message: status.map { "HTTP status \($0): \(message)" } ?? message)
        }

        /// The JSON of the `AGY_ERROR: {…}` line `agy` writes to stderr when a turn ends on an agent or model failure.
        static func errorLine(in stderr: String) -> [String: Any]? {
            for line in stderr.split(whereSeparator: \.isNewline) {
                guard let range = line.range(of: "AGY_ERROR: ") else { continue }
                let json = Data(line[range.upperBound...].utf8)
                if let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] { return object }
            }
            return nil
        }

        /// The `agy` to run.
        static func executable(environment: [String: String]) -> String {
            resolveExecutable("agy", environment: environment)
        }

        /// `base` without the variables that would bill the call to a Gemini API key or a Google Cloud project instead
        /// of the plan the CLI is signed in to.
        static func environment(base: [String: String]) -> [String: String] {
            base.filter { name, _ in !removedVariables.contains(name) }
        }

        /// The variables `environment(base:)` removes.
        static let removedVariables = ["GEMINI_API_KEY", "GOOGLE_API_KEY", "AGY_ADC_AUTH", "GOOGLE_GENAI_USE_VERTEXAI"]

        func run(_ request: CLIRequest) async throws -> CLIResult {
            guard request.images.isEmpty else {
                throw CLIModelError.unsupported("images, which agy's print mode does not take")
            }
            let scratch = try CLIGeneration.makeScratchDirectory(prefix: "atelier-agy")
            defer { try? FileManager.default.removeItem(at: scratch) }
            try Self.writeFiles(for: request, into: scratch)
            let environment = Self.environment(base: environment)
            let output = try await runner.run(
                executable: Self.executable(environment: environment),
                arguments: arguments(for: request, scratch: scratch),
                stdin: try Self.standardInput(for: request),
                workingDirectory: scratch,
                environment: environment)
            var result = try Self.parse(
                output: try checkedOutput(
                    output, terminalEvents: ["result"], eventKey: "event",
                    limitPhrases: CLIModelError.agyLimitPhrases),
                stderr: String(decoding: output.stderr, as: UTF8.self), schemaRequested: request.schema != nil)
            if let schema = request.schema {
                result.text = LenientSchema.completed(result.text, schema: schema)
            }
            return result
        }
    }
#endif
