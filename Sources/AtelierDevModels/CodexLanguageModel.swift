#if os(macOS)
    import AtelierDesigner
    import Foundation
    import FoundationModels

    /// OpenAI models through `codex exec`, billed to the signed-in ChatGPT plan.
    ///
    /// Runs `ATELIER_CODEX_PATH` when set, else `codex` from the login shell's PATH with `NODENV_VERSION=22.18.0`
    /// unless the environment already sets one (nodenv installs `codex` under that Node version only). Each call runs
    /// in a fresh directory that holds only its instructions, schema and images, with Codex's agent features off and
    /// without the OpenAI API keys, so it always bills the ChatGPT plan.
    public struct CodexLanguageModel: LanguageModel {
        /// The model ID passed to `--model`, such as `gpt-6-astra`.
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
                model: CodexLanguageModel,
                streamingInto channel: LanguageModelExecutorGenerationChannel
            ) async throws {
                try await CLIGeneration.respond(to: request, into: channel, run: model.run)
            }
        }

        /// Codex agent features that add tools or context to every call. None are needed to answer one prompt.
        static let disabledFeatures = [
            "apps", "browser_use", "browser_use_external", "browser_use_full_cdp_access", "computer_use",
            "image_generation", "multi_agent", "plugins", "plugin_sharing", "remote_plugin", "skill_search",
            "skill_mcp_dependency_install", "shell_tool", "unified_exec", "unified_exec_zsh_fork", "goals",
            "personality", "hooks", "tool_suggest", "sleep_tool", "in_app_browser", "in_app_chat", "in_app_dictation",
            "in_app_local_automation", "mentions_v2", "collaboration_modes", "guardian_approval",
        ]

        /// The command-line arguments for one call. They name files in `scratch` (`instructions.md`, `schema.json`,
        /// `image-<n>.png`) that the call writes before it runs. The prompt goes on stdin, because `--image` takes
        /// several values and would swallow a positional prompt.
        public func arguments(for request: CLIRequest, scratch: URL) -> [String] {
            var arguments = ["exec"]
            for feature in Self.disabledFeatures {
                arguments += ["--disable", feature]
            }
            arguments += [
                "--config", "model_instructions_file=\"\(scratch.appending(path: "instructions.md").path())\"",
                "--config", #"web_search="disabled""#,
                "--model", model, "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral", "--json",
            ]
            if let effort = CLIGeneration.effort(request.reasoning) {
                arguments += ["--config", "model_reasoning_effort=\"\(effort)\""]
            }
            if request.schema != nil {
                arguments += ["--output-schema", scratch.appending(path: "schema.json").path()]
            }
            for index in request.images.indices {
                arguments += ["--image", scratch.appending(path: "image-\(index + 1).png").path()]
            }
            return arguments
        }

        /// Writes the files `arguments(for:scratch:)` names into `scratch`.
        static func writeFiles(for request: CLIRequest, into scratch: URL) throws {
            let instructions = request.instructions.isEmpty ? "You are a helpful assistant." : request.instructions
            try Data(instructions.utf8).write(to: scratch.appending(path: "instructions.md"))
            if let schema = request.schema {
                try Data(StrictSchema.from(schema).utf8).write(to: scratch.appending(path: "schema.json"))
            }
            for (index, image) in request.images.enumerated() {
                try CLIGeneration.png(image).write(to: scratch.appending(path: "image-\(index + 1).png"))
            }
        }

        /// The answer and usage from `codex exec --json` output: the last agent message and the turn's usage.
        ///
        /// `turn.failed` fails the call. An `error` event does too, but only when the turn never completes with an
        /// answer: Codex reports recoverable trouble, such as a reconnect, as `error` and then carries on.
        public static func parse(output: Data) throws -> CLIResult {
            var text: String?
            var usage: [String: Any]?
            var lastError: [String: Any]?
            for event in jsonEvents(in: output) {
                switch event["type"] as? String {
                case "item.completed":
                    if let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message" {
                        text = item["text"] as? String
                    }
                case "turn.completed":
                    usage = event["usage"] as? [String: Any] ?? [:]
                case "turn.failed":
                    throw reported(event)
                case "error":
                    lastError = event
                default:
                    continue
                }
            }
            guard let text, let usage else {
                if let lastError { throw reported(lastError) }
                throw CLIModelError.truncated(String(decoding: output, as: UTF8.self))
            }
            return CLIResult(
                text: text, inputTokens: usage["input_tokens"] as? Int ?? 0,
                cachedInputTokens: usage["cached_input_tokens"] as? Int ?? 0,
                outputTokens: usage["output_tokens"] as? Int ?? 0,
                reasoningTokens: usage["reasoning_output_tokens"] as? Int ?? 0)
        }

        /// A `turn.failed` or `error` event as an error, classified by its message.
        private static func reported(_ event: [String: Any]) -> CLIModelError {
            let message =
                (event["error"] as? [String: Any])?["message"] as? String ?? event["message"] as? String ?? "\(event)"
            let kind: GenerationRecord.Failure.Kind =
                CLIModelError.mentions(message, CLIModelError.codexLimitPhrases)
                ? .limit : CLIModelError.classify(subtype: nil, message: message)
            return .reported(kind: kind, subtype: nil, message: message)
        }

        /// The `codex` to run.
        static func executable(environment: [String: String]) -> String {
            resolveExecutable("codex", environment: environment)
        }

        /// `base` without the API keys that would bill the call to an API account instead of the ChatGPT plan
        /// (`OPENAI_API_KEY`, `CODEX_API_KEY`), and with the Node version nodenv needs to find `codex` unless `base`
        /// already names one.
        static func environment(base: [String: String]) -> [String: String] {
            var environment = base.filter { name, _ in !removedVariables.contains(name) }
            if environment["NODENV_VERSION"] == nil { environment["NODENV_VERSION"] = "22.18.0" }
            return environment
        }

        /// The variables `environment(base:)` removes.
        static let removedVariables = ["OPENAI_API_KEY", "CODEX_API_KEY"]

        func run(_ request: CLIRequest) async throws -> CLIResult {
            let scratch = try CLIGeneration.makeScratchDirectory(prefix: "atelier-codex")
            defer { try? FileManager.default.removeItem(at: scratch) }
            try Self.writeFiles(for: request, into: scratch)
            let environment = Self.environment(base: environment)
            let output = try await runner.run(
                executable: Self.executable(environment: environment),
                arguments: arguments(for: request, scratch: scratch),
                stdin: Data(request.prompt.utf8),
                workingDirectory: scratch,
                environment: environment)
            return try Self.parse(
                output: try checkedOutput(
                    output, terminalEvents: ["turn.completed", "turn.failed", "error"],
                    limitPhrases: CLIModelError.codexLimitPhrases))
        }
    }
#endif
