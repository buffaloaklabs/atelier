// `LanguageModel` providers that run a vendor's own CLI as a subprocess, so development and eval
// runs on this Mac bill to a Claude or ChatGPT subscription instead of an API account.
// Mac-only and single-shot: no tool calling, and earlier turns are flattened into the prompt.

import CoreGraphics
import Foundation
import FoundationModels

/// What an executor extracts from a generation request, independent of which CLI runs it.
struct CLIRequest: Sendable {
    var instructions: String
    var prompt: String
    var images: [CGImage]
    /// JSON Schema text for guided generation, or nil for free text.
    var schema: String?
    var reasoning: ContextOptions.ReasoningLevel?
}

struct CLIResult: Sendable {
    var text: String
    var inputTokens: Int
    var cachedInputTokens: Int
    var outputTokens: Int
    var reasoningTokens: Int
}

enum CLIModelError: Error, CustomStringConvertible {
    case launch(String)
    case failed(status: Int32, stderr: String)
    case unparseable(String)
    case unsupported(String)

    var description: String {
        switch self {
        case .launch(let message): "could not launch CLI: \(message)"
        case .failed(let status, let stderr): "CLI exited \(status): \(stderr.suffix(800))"
        case .unparseable(let output): "could not find a result in CLI output: \(output.suffix(800))"
        case .unsupported(let what): "not supported by CLI-backed models: \(what)"
        }
    }
}

/// Shared executor logic for CLI-backed models: flatten the request, run the CLI, report the result.
enum CLIGeneration {
    static func respond(
        to request: LanguageModelExecutorGenerationRequest, into channel: LanguageModelExecutorGenerationChannel,
        run: (CLIRequest) async throws -> CLIResult
    ) async throws {
        if !request.enabledToolDefinitions.isEmpty { throw CLIModelError.unsupported("tool calling") }
        let result = try await run(try flatten(request))
        await channel.send(.response(action: .appendText(result.text, tokenCount: result.outputTokens)))
        await channel.send(
            .response(
                action: .updateUsage(
                    input: .init(totalTokenCount: result.inputTokens, cachedTokenCount: result.cachedInputTokens),
                    output: .init(totalTokenCount: result.outputTokens, reasoningTokenCount: result.reasoningTokens))))
    }

    static let capabilities = LanguageModelCapabilities([.vision, .guidedGeneration, .reasoning])

    /// Instructions become the system prompt. The final prompt is the message; any earlier
    /// turns are replayed above it as labeled text, since each CLI call starts a fresh session.
    static func flatten(_ request: LanguageModelExecutorGenerationRequest) throws -> CLIRequest {
        var instructions: [String] = []
        var turns: [(role: String, text: String)] = []
        var images: [CGImage] = []
        for entry in request.transcript {
            switch entry {
            case .instructions(let value):
                instructions.append(text(of: value.segments, images: &images))
            case .prompt(let value):
                turns.append(("User", text(of: value.segments, images: &images)))
            case .response(let value):
                var ignored: [CGImage] = []
                turns.append(("Assistant", text(of: value.segments, images: &ignored)))
            case .toolCalls, .toolOutput:
                throw CLIModelError.unsupported("tool calling")
            case .reasoning:
                continue
            @unknown default:
                continue
            }
        }
        guard let last = turns.popLast(), last.role == "User" else { throw CLIModelError.unsupported("a transcript that does not end with a prompt") }
        let history = turns.map { "\($0.role): \($0.text)" }.joined(separator: "\n\n")
        let prompt = history.isEmpty ? last.text : "Earlier conversation:\n\n\(history)\n\nUser: \(last.text)"
        let schema = try request.schema.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        return CLIRequest(
            instructions: instructions.joined(separator: "\n\n"), prompt: prompt, images: images, schema: schema,
            reasoning: request.contextOptions.reasoningLevel)
    }

    private static func text(of segments: [Transcript.Segment], images: inout [CGImage]) -> String {
        var parts: [String] = []
        for segment in segments {
            switch segment {
            case .text(let text): parts.append(text.content)
            case .structure(let structure): parts.append(structure.content.jsonString)
            case .attachment(let attachment):
                if case .image(let image) = attachment.content {
                    images.append(image.cgImage)
                    parts.append("[image \(images.count)]")
                }
            @unknown default: continue
            }
        }
        return parts.joined(separator: "\n")
    }
}

// MARK: - Claude Code

/// Claude through `claude --print`, billed to the signed-in Claude subscription.
struct ClaudeCodeLanguageModel: LanguageModel, Hashable {
    var model: String
    var capabilities: LanguageModelCapabilities { CLIGeneration.capabilities }
    var executorConfiguration: ClaudeCodeLanguageModel { self }

    struct Executor: LanguageModelExecutor {
        let configuration: ClaudeCodeLanguageModel
        init(configuration: ClaudeCodeLanguageModel) throws { self.configuration = configuration }
        func prewarm(model: ClaudeCodeLanguageModel, transcript: Transcript) {}
        func respond(
            to request: LanguageModelExecutorGenerationRequest, model: ClaudeCodeLanguageModel,
            streamingInto channel: LanguageModelExecutorGenerationChannel
        ) async throws {
            try await CLIGeneration.respond(to: request, into: channel, run: model.run)
        }
    }

    func run(_ request: CLIRequest) async throws -> CLIResult {
        var content: [[String: Any]] = [["type": "text", "text": request.prompt]]
        for image in request.images {
            guard let png = pngData(image) else { continue }
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()]])
        }
        var input = try JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content]])
        input.append(0x0A)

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
        if let effort = effort(request.reasoning) { arguments += ["--effort", effort] }

        let output = try await runCLI(executable: "claude", arguments: arguments, stdin: input)
        for line in output.split(separator: 0x0A) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], event["type"] as? String == "result"
            else { continue }
            if event["is_error"] as? Bool == true { throw CLIModelError.failed(status: 0, stderr: "\(event["result"] ?? event)") }
            let text: String
            if let structured = event["structured_output"] {
                text = String(decoding: try JSONSerialization.data(withJSONObject: structured), as: UTF8.self)
            } else {
                text = event["result"] as? String ?? ""
            }
            let usage = event["usage"] as? [String: Any] ?? [:]
            let cached = usage["cache_read_input_tokens"] as? Int ?? 0
            let input = (usage["input_tokens"] as? Int ?? 0) + (usage["cache_creation_input_tokens"] as? Int ?? 0) + cached
            let reasoning = (usage["output_tokens_details"] as? [String: Any])?["thinking_tokens"] as? Int ?? 0
            return CLIResult(text: text, inputTokens: input, cachedInputTokens: cached, outputTokens: usage["output_tokens"] as? Int ?? 0, reasoningTokens: reasoning)
        }
        throw CLIModelError.unparseable(String(decoding: output, as: UTF8.self))
    }

    private func effort(_ level: ContextOptions.ReasoningLevel?) -> String? {
        switch level {
        case nil: nil
        case .light?: "low"
        case .moderate?: "medium"
        case .deep?: "high"
        case .custom(let value)?: value
        @unknown default: nil
        }
    }
}

// MARK: - Codex

/// OpenAI models through `codex exec`, billed to the signed-in ChatGPT plan.
struct CodexLanguageModel: LanguageModel, Hashable {
    var model: String
    var capabilities: LanguageModelCapabilities { CLIGeneration.capabilities }
    var executorConfiguration: CodexLanguageModel { self }

    struct Executor: LanguageModelExecutor {
        let configuration: CodexLanguageModel
        init(configuration: CodexLanguageModel) throws { self.configuration = configuration }
        func prewarm(model: CodexLanguageModel, transcript: Transcript) {}
        func respond(
            to request: LanguageModelExecutorGenerationRequest, model: CodexLanguageModel,
            streamingInto channel: LanguageModelExecutorGenerationChannel
        ) async throws {
            try await CLIGeneration.respond(to: request, into: channel, run: model.run)
        }
    }

    /// Codex agent features that add tools or context to every call. None are needed to answer one prompt.
    private static let disabledFeatures = [
        "apps", "browser_use", "browser_use_external", "browser_use_full_cdp_access", "computer_use", "image_generation",
        "multi_agent", "plugins", "plugin_sharing", "remote_plugin", "skill_search", "skill_mcp_dependency_install",
        "shell_tool", "unified_exec", "unified_exec_zsh_fork", "goals", "personality", "hooks", "tool_suggest", "sleep_tool",
        "in_app_browser", "in_app_chat", "in_app_dictation", "in_app_local_automation", "mentions_v2", "collaboration_modes",
        "guardian_approval",
    ]

    func run(_ request: CLIRequest) async throws -> CLIResult {
        let scratch = FileManager.default.temporaryDirectory.appending(path: "atelier-codex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let instructionsFile = scratch.appending(path: "instructions.md")
        try (request.instructions.isEmpty ? "You are a helpful assistant." : request.instructions).write(to: instructionsFile, atomically: true, encoding: .utf8)
        var arguments = ["exec"]
        for feature in Self.disabledFeatures { arguments += ["--disable", feature] }
        arguments += [
            "-c", "model_instructions_file=\"\(instructionsFile.path())\"", "-c", "web_search=\"disabled\"",
            "--model", model, "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral", "--json",
        ]
        if let effort = effort(request.reasoning) { arguments += ["-c", "model_reasoning_effort=\"\(effort)\""] }
        if let schema = request.schema {
            let schemaFile = scratch.appending(path: "schema.json")
            try Data(StrictSchema.from(schema).utf8).write(to: schemaFile)
            arguments += ["--output-schema", schemaFile.path()]
        }
        for (index, image) in request.images.enumerated() {
            guard let png = pngData(image) else { continue }
            let file = scratch.appending(path: "image-\(index + 1).png")
            try png.write(to: file)
            arguments += ["--image", file.path()]
        }
        // The prompt goes on stdin: `--image` takes several values and would swallow a positional prompt.
        let output = try await runCLI(executable: "codex", arguments: arguments, stdin: Data(request.prompt.utf8), workDir: scratch)

        var text: String?
        var usage: [String: Any] = [:]
        for line in output.split(separator: 0x0A) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            switch event["type"] as? String {
            case "item.completed":
                if let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message" { text = item["text"] as? String }
            case "turn.completed":
                usage = event["usage"] as? [String: Any] ?? [:]
            case "turn.failed", "error":
                throw CLIModelError.failed(status: 0, stderr: "\(event)")
            default:
                continue
            }
        }
        guard let text else { throw CLIModelError.unparseable(String(decoding: output, as: UTF8.self)) }
        return CLIResult(
            text: text, inputTokens: usage["input_tokens"] as? Int ?? 0, cachedInputTokens: usage["cached_input_tokens"] as? Int ?? 0,
            outputTokens: usage["output_tokens"] as? Int ?? 0, reasoningTokens: usage["reasoning_output_tokens"] as? Int ?? 0)
    }

    private func effort(_ level: ContextOptions.ReasoningLevel?) -> String? {
        switch level {
        case nil: nil
        case .light?: "low"
        case .moderate?: "medium"
        case .deep?: "high"
        case .custom(let value)?: value
        @unknown default: nil
        }
    }
}

/// Converts an encoded `GenerationSchema` into what both vendors' strict structured outputs accept:
/// every object lists all of its properties as required and sets `additionalProperties: false`, and
/// FoundationModels' own `x-order` and `title` keys are dropped (Claude's strict validator rejects them).
enum StrictSchema {
    static func from(_ json: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return json }
        let fixed = visit(object)
        guard let data = try? JSONSerialization.data(withJSONObject: fixed, options: [.sortedKeys]) else { return json }
        return String(decoding: data, as: UTF8.self)
    }

    private static func visit(_ value: Any) -> Any {
        if let array = value as? [Any] { return array.map(visit) }
        guard var dict = value as? [String: Any] else { return value }
        dict["x-order"] = nil
        dict["title"] = nil
        for (key, child) in dict { dict[key] = visit(child) }
        if let properties = dict["properties"] as? [String: Any] {
            dict["required"] = properties.keys.sorted()
            dict["additionalProperties"] = false
        }
        return dict
    }
}

// MARK: - Subprocess

/// `ATELIER_<NAME>_PATH` wins; for `claude`, the native installer's copy beats an older one elsewhere
/// on PATH (a stale Homebrew `claude` shadows it in the login shell on this Mac).
private func resolveExecutable(_ name: String) -> String {
    let environment = ProcessInfo.processInfo.environment
    if let override = environment["ATELIER_\(name.uppercased())_PATH"] { return override }
    let native = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/\(name)").path()
    if name == "claude", FileManager.default.isExecutableFile(atPath: native) { return native }
    return name
}

/// Runs `executable` found on the login shell's PATH (a GUI-launched app does not inherit it).
private func runCLI(executable name: String, arguments: [String], stdin: Data, workDir: URL? = nil) async throws -> Data {
    let executable = resolveExecutable(name)
    return try await Task.detached {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        // `exec "$0" "$@"` runs the tool with arguments passed through untouched by the shell.
        process.arguments = ["-l", "-c", "exec \"$0\" \"$@\"", executable] + arguments
        let cwd = workDir ?? FileManager.default.temporaryDirectory.appending(path: "atelier-cli-cwd")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        process.currentDirectoryURL = cwd
        var environment = ProcessInfo.processInfo.environment
        // nodenv installs codex under one Node version only; resolve it regardless of the cwd.
        if name == "codex", environment["NODENV_VERSION"] == nil { environment["NODENV_VERSION"] = "22.18.0" }
        process.environment = environment
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { throw CLIModelError.launch(String(describing: error)) }
        input.fileHandleForWriting.write(stdin)
        try input.fileHandleForWriting.close()
        // Drain stderr concurrently so a full pipe cannot stall the child.
        let stderrTask = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let stderr = await stderrTask.value
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: stderr, as: UTF8.self) + String(decoding: data.suffix(1500), as: UTF8.self)
            throw CLIModelError.failed(status: process.terminationStatus, stderr: detail)
        }
        return data
    }.value
}
