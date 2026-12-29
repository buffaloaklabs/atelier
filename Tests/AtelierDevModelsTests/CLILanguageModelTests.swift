#if os(macOS)
    import CoreGraphics
    import AtelierDesigner
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierDevModels

    @Generable(description: "A primary color")
    struct PrimaryColor {
        @Guide(description: "A primary color")
        var color: String
    }

    struct CLILanguageModelTests {
        private let scratch = URL(filePath: "/tmp/atelier-test-scratch")

        /// Models whose arguments are read and which never run.
        private let idleClaude = ClaudeCodeLanguageModel(
            model: "claude-sonnet-5", runner: FakeSubprocess(stdout: Data()), environment: [:])
        private let idleCodex = CodexLanguageModel(
            model: "gpt-6-astra", runner: FakeSubprocess(stdout: Data()), environment: [:])

        private func cliRequest(
            schema: String? = #"{"type":"object","properties":{"color":{"type":"string"}}}"#,
            reasoning: ContextOptions.ReasoningLevel? = .moderate
        ) -> CLIRequest {
            CLIRequest(
                instructions: "You name colors.", prompt: "Name a primary color.", images: [], schema: schema,
                reasoning: reasoning)
        }

        // MARK: Claude Code

        @Test func claudeArgumentsDisableToolsSettingsAndMCP() throws {
            let request = cliRequest()
            let arguments = idleClaude.arguments(for: request, scratch: scratch)
            #expect(arguments.value(after: "--model") == "claude-sonnet-5")
            #expect(arguments.value(after: "--system-prompt") == "You name colors.")
            #expect(arguments.value(after: "--tools") == "")
            #expect(arguments.value(after: "--setting-sources") == "")
            #expect(arguments.contains("--strict-mcp-config"))
            #expect(arguments.value(after: "--mcp-config") == #"{"mcpServers":{}}"#)
            #expect(arguments.contains("--no-session-persistence"))
            #expect(arguments.contains("--print"))
            #expect(arguments.value(after: "--input-format") == "stream-json")
            #expect(arguments.value(after: "--output-format") == "stream-json")
            #expect(arguments.value(after: "--json-schema") == StrictSchema.from(try #require(request.schema)))
            #expect(arguments.value(after: "--effort") == "medium")
            #expect(arguments.allSatisfy { !$0.hasPrefix("-") || $0.hasPrefix("--") })

            let plain = idleClaude.arguments(
                for: cliRequest(schema: nil, reasoning: nil), scratch: scratch)
            #expect(!plain.contains("--json-schema"))
            #expect(!plain.contains("--effort"))
        }

        @Test func claudeParseReadsStructuredOutputAndUsage() throws {
            let result = try ClaudeCodeLanguageModel.parse(output: try recording("claude-code-structured"))
            #expect(result.text == #"{"color":"Blue"}"#)
            #expect(result.inputTokens == 994)
            #expect(result.cachedInputTokens == 0)
            #expect(result.outputTokens == 61)
            #expect(result.reasoningTokens == 7)
        }

        @Test func claudeParseSurfacesErrorResult() throws {
            let output = Data(
                """
                {"type":"system","subtype":"init"}
                {"type":"result","subtype":"error_during_execution","is_error":true,"result":"API Error: 529 overloaded"}

                """.utf8)
            #expect {
                try ClaudeCodeLanguageModel.parse(output: output)
            } throws: { error in
                "\(error)".contains("529 overloaded")
            }
            #expect(throws: CLIModelError.self) {
                try ClaudeCodeLanguageModel.parse(output: Data(#"{"type":"system"}"#.utf8))
            }
        }

        @Test func claudeParseRejectsProseWhenASchemaWasRequested() throws {
            let output = Data(
                #"{"type":"result","subtype":"success","is_error":false,"result":"Blue is a primary color."}"#.utf8)
            #expect(try ClaudeCodeLanguageModel.parse(output: output).text == "Blue is a primary color.")
            #expect {
                try ClaudeCodeLanguageModel.parse(output: output, schemaRequested: true)
            } throws: { error in
                "\(error)".contains("structured output")
            }
            let structured = try ClaudeCodeLanguageModel.parse(
                output: try recording("claude-code-structured"), schemaRequested: true)
            #expect(structured.text == #"{"color":"Blue"}"#)
        }

        @Test func claudeModelRunsThroughASessionWithGuidedGeneration() async throws {
            let runner = FakeSubprocess(stdout: try recording("claude-code-structured"))
            let model = ClaudeCodeLanguageModel(model: "claude-sonnet-5", runner: runner)
            let session = LanguageModelSession(model: model, instructions: "You name colors.")
            let response = try await session.respond(to: "Name a primary color.", generating: PrimaryColor.self)
            #expect(response.content.color == "Blue")
            #expect(response.usage.input.totalTokenCount == 994)

            let call = try #require(runner.calls.first)
            #expect(runner.calls.count == 1)
            #expect(call.arguments.value(after: "--system-prompt") == "You name colors.")
            #expect(call.arguments.contains("--json-schema"))
            let message = try #require(try JSONSerialization.jsonObject(with: call.stdin) as? [String: Any])
            #expect(message["type"] as? String == "user")
            #expect(String(decoding: call.stdin, as: UTF8.self).contains("Name a primary color."))
            let workingDirectory = try #require(call.workingDirectory)
            #expect(!FileManager.default.fileExists(atPath: workingDirectory.path))
        }

        @Test func claudeModelReportsANonZeroExit() async throws {
            let runner = FakeSubprocess(stdout: Data(), stderr: Data("not logged in".utf8), status: 1)
            let model = ClaudeCodeLanguageModel(model: "claude-sonnet-5", runner: runner)
            await #expect {
                _ = try await LanguageModelSession(model: model).respond(to: "Hi")
            } throws: { error in
                "\(error)".contains("not logged in")
            }
        }

        private let parentEnvironment = [
            "PATH": "/usr/bin:/bin", "HOME": "/home/tester", "LANG": "en_US.UTF-8",
            "ANTHROPIC_API_KEY": "sk-ant-test", "ANTHROPIC_AUTH_TOKEN": "token", "ANTHROPIC_BASE_URL": "https://proxy",
            "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CODE_USE_BEDROCK": "1",
            "OPENAI_API_KEY": "sk-openai-test", "CODEX_API_KEY": "codex-test",
        ]

        @Test func claudeChildEnvironmentDropsAPIKeysAndParentSessionVariables() async throws {
            let environment = ClaudeCodeLanguageModel.environment(base: parentEnvironment)
            for name in [
                "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDECODE",
                "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_USE_BEDROCK",
            ] {
                #expect(environment[name] == nil, "\(name)")
            }
            #expect(environment["PATH"] == "/usr/bin:/bin")
            #expect(environment["HOME"] == "/home/tester")
            #expect(environment["LANG"] == "en_US.UTF-8")

            let runner = FakeSubprocess(stdout: try recording("claude-code-structured"))
            let model = ClaudeCodeLanguageModel(
                model: "claude-sonnet-5", runner: runner, environment: parentEnvironment)
            _ = try await model.run(cliRequest())
            let call = try #require(runner.calls.first)
            #expect(call.environment == environment)
        }

        @Test func codexChildEnvironmentDropsAPIKeys() async throws {
            let environment = CodexLanguageModel.environment(base: parentEnvironment)
            #expect(environment["OPENAI_API_KEY"] == nil)
            #expect(environment["CODEX_API_KEY"] == nil)
            #expect(environment["PATH"] == "/usr/bin:/bin")
            #expect(environment["HOME"] == "/home/tester")
            #expect(environment["NODENV_VERSION"] == "22.18.0")

            let runner = FakeSubprocess(stdout: try recording("codex-structured"))
            let model = CodexLanguageModel(model: "gpt-6-astra", runner: runner, environment: parentEnvironment)
            _ = try await model.run(cliRequest())
            let call = try #require(runner.calls.first)
            #expect(call.environment == environment)
        }

        @Test func claudeExecutableHonorsTheOverride() {
            #expect(
                ClaudeCodeLanguageModel.executable(environment: ["ATELIER_CLAUDE_PATH": "/opt/claude"]) == "/opt/claude"
            )
        }

        // MARK: Codex

        @Test func codexArgumentsDisableAgentFeaturesAndWriteSchemaFile() async throws {
            let runner = FakeSubprocess(stdout: try recording("codex-structured"))
            let model = CodexLanguageModel(model: "gpt-6-astra", runner: runner)
            let request = cliRequest(reasoning: .deep)
            let result = try await model.run(request)
            #expect(result.text == #"{"color":"red"}"#)

            let call = try #require(runner.calls.first)
            let arguments = call.arguments
            let scratch = try #require(call.workingDirectory)
            #expect(arguments.first == "exec")
            #expect(Set(arguments.values(after: "--disable")) == Set(CodexLanguageModel.disabledFeatures))
            #expect(arguments.values(after: "--disable").count == CodexLanguageModel.disabledFeatures.count)
            #expect(arguments.value(after: "--model") == "gpt-6-astra")
            #expect(arguments.value(after: "--sandbox") == "read-only")
            for flag in ["--skip-git-repo-check", "--ephemeral", "--json"] {
                #expect(arguments.contains(flag), "\(flag)")
            }
            let configs = arguments.values(after: "--config")
            #expect(configs.contains(#"web_search="disabled""#))
            #expect(configs.contains(#"model_reasoning_effort="high""#))
            #expect(
                configs.contains("model_instructions_file=\"\(scratch.appending(path: "instructions.md").path())\""))
            #expect(arguments.value(after: "--output-schema") == scratch.appending(path: "schema.json").path())
            #expect(arguments.allSatisfy { !$0.hasPrefix("-") || $0.hasPrefix("--") })

            #expect(call.files["schema.json"] == Data(StrictSchema.from(try #require(request.schema)).utf8))
            #expect(call.files["instructions.md"] == Data("You name colors.".utf8))
            #expect(call.stdin == Data("Name a primary color.".utf8))
            #expect(!FileManager.default.fileExists(atPath: scratch.path))
        }

        @Test func codexResolvesNodenvVersionUnlessSet() async throws {
            #expect(CodexLanguageModel.environment(base: ["HOME": "/x"])["NODENV_VERSION"] == "22.18.0")
            #expect(CodexLanguageModel.environment(base: ["NODENV_VERSION": "24.1.0"])["NODENV_VERSION"] == "24.1.0")
            #expect(CodexLanguageModel.executable(environment: ["ATELIER_CODEX_PATH": "/opt/codex"]) == "/opt/codex")
        }

        @Test func codexArgumentsAttachImagesAsFiles() throws {
            var request = cliRequest(schema: nil, reasoning: nil)
            let context = try #require(
                CGContext(
                    data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            request.images = [try #require(context.makeImage()), try #require(context.makeImage())]
            let arguments = idleCodex.arguments(for: request, scratch: scratch)
            #expect(
                arguments.values(after: "--image") == [
                    scratch.appending(path: "image-1.png").path(), scratch.appending(path: "image-2.png").path(),
                ])
            #expect(!arguments.contains("--output-schema"))
        }

        @Test func codexParseReadsAgentMessageAndUsage() throws {
            let result = try CodexLanguageModel.parse(output: try recording("codex-structured"))
            #expect(result.text == #"{"color":"red"}"#)
            #expect(result.inputTokens == 5714)
            #expect(result.cachedInputTokens == 0)
            #expect(result.outputTokens == 15)
            #expect(result.reasoningTokens == 0)
        }

        @Test func codexParseToleratesAnErrorEventThatTheTurnRecoversFrom() throws {
            let output = Data(
                """
                {"type":"turn.started"}
                {"type":"error","message":"Reconnecting... 1/5"}
                {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"{\\"color\\":\\"red\\"}"}}
                {"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":2}}

                """.utf8)
            let result = try CodexLanguageModel.parse(output: output)
            #expect(result.text == #"{"color":"red"}"#)
            #expect(result.inputTokens == 10)
        }

        @Test func codexParseFailsOnAnErrorEventWithNoAnswer() throws {
            let output = Data(
                """
                {"type":"turn.started"}
                {"type":"error","message":"stream disconnected before completion"}

                """.utf8)
            #expect {
                try CodexLanguageModel.parse(output: output)
            } throws: { error in
                "\(error)".contains("stream disconnected")
            }
        }

        @Test func codexParseRequiresTurnCompletedEvenWithAnAnswer() throws {
            let unfinished = Data(
                """
                {"type":"turn.started"}
                {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"{\\"color\\":\\"red\\"}"}}

                """.utf8)
            // An answer without `turn.completed` is a truncated stream, which a retry may complete.
            #expect {
                try CodexLanguageModel.parse(output: unfinished)
            } throws: { error in
                guard case CLIModelError.truncated = error else { return false }
                return true
            }
            let interrupted = Data(
                """
                {"type":"turn.started"}
                {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"{\\"color\\":\\"red\\"}"}}
                {"type":"error","message":"stream disconnected before completion"}

                """.utf8)
            #expect {
                try CodexLanguageModel.parse(output: interrupted)
            } throws: { error in
                "\(error)".contains("stream disconnected")
            }
        }

        /// The error `parse` throws for `output`.
        private func claudeError(_ lines: String, schemaRequested: Bool = true) -> CLIModelError? {
            do {
                _ = try ClaudeCodeLanguageModel.parse(output: Data(lines.utf8), schemaRequested: schemaRequested)
                return nil
            } catch {
                return error as? CLIModelError
            }
        }

        /// A `structured_output` that is no object or array is no answer, and must not end the process (decision 1673).
        @Test(arguments: ["null", #""text""#, "3", "true"])
        func aClaudeStructuredOutputThatIsNoObjectIsNoAnswer(value: String) throws {
            let line =
                #"{"type":"result","subtype":"success","is_error":false,"result":"Red.","structured_output":"#
                + value + "}"
            guard case .unparseable(let answer)? = claudeError(line) else {
                Issue.record("\(String(describing: claudeError(line)))")
                return
            }
            #expect(answer == "Red.")
            // With no schema asked for, the text is the answer.
            #expect(try ClaudeCodeLanguageModel.parse(output: Data(line.utf8)).text == "Red.")
        }

        @Test func claudeResultErrorsAreClassifiedBySubtypeAndMessage() throws {
            let cases: [(String, GenerationRecord.Failure.Kind)] = [
                // Structured-output retries exhausted: the model could not produce valid output.
                (
                    #"{"type":"result","subtype":"error_max_structured_output_retries","is_error":true,"result":"Failed to provide valid structured output after 5 attempts"}"#,
                    .answer
                ),
                (
                    #"{"type":"result","subtype":"error_max_turns","is_error":true,"result":"Reached maximum number of turns (1)"}"#,
                    .answer
                ),
                // The prompt does not fit: sending it again cannot help.
                (#"{"type":"result","subtype":"success","is_error":true,"result":"Prompt is too long"}"#, .setup),
                (
                    #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"API Error: 529 overloaded"}"#,
                    .transport
                ),
                // A usage limit: this wording has not been observed from the installed `claude`.
                (
                    #"{"type":"result","subtype":"success","is_error":true,"result":"Claude AI usage limit reached|1790000000"}"#,
                    .limit
                ),
                (
                    #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Something else went wrong"}"#,
                    .transport
                ),
            ]
            for (line, kind) in cases {
                let error = try #require(claudeError(line), "\(line)")
                #expect(error.failureKind == kind, "\(line)")
                #expect(error.rawAnswer == nil, "\(line)")
            }
        }

        @Test func claudeOutputWithNoResultEventIsATruncatedStream() throws {
            let error = try #require(claudeError(#"{"type":"system","subtype":"init"}"#))
            guard case .truncated = error else {
                Issue.record("\(error)")
                return
            }
            #expect(error.failureKind == .transport)
        }

        @Test func claudeProseWhenASchemaWasRequestedIsTheModelsAnswer() throws {
            let error = try #require(
                claudeError(
                    #"{"type":"result","subtype":"success","is_error":false,"result":"Blue is a primary color."}"#))
            #expect(error.failureKind == .answer)
            #expect(error.rawAnswer == "Blue is a primary color.")
        }

        @Test func codexFailuresAreClassifiedByMessage() throws {
            let cases: [(String, GenerationRecord.Failure.Kind)] = [
                // The wording `codex` printed when the ChatGPT plan's limit was reached, on 2026-09-28.
                (
                    #"{"type":"turn.failed","error":{"message":"You've hit your usage limit. … try again at 8:00 PM."}}"#,
                    .limit
                ),
                (#"{"type":"error","message":"You’ve hit your usage limit. … try again at 8:00 PM."}"#, .limit),
                (
                    #"{"type":"turn.failed","error":{"message":"Your input exceeds the context window of this model."}}"#,
                    .setup
                ),
                (#"{"type":"error","message":"stream disconnected before completion"}"#, .transport),
                // Output that simply stops, with no answer and no error, is a truncated stream.
                (#"{"type":"turn.started"}"#, .transport),
            ]
            for (line, kind) in cases {
                #expect {
                    try CodexLanguageModel.parse(output: Data(line.utf8))
                } throws: { error in
                    (error as? CLIModelError)?.failureKind == kind
                }
            }
        }

        @Test func cliErrorsClassifyThemselves() {
            #expect(CLIModelError.launch("no such file").failureKind == .setup)
            #expect(CLIModelError.unsupported("tools").failureKind == .setup)
            #expect(CLIModelError.failed(status: 1, stderr: "boom").failureKind == .transport)
            // A call that runs to the time limit is the model still working, not a network failure.
            #expect(CLIModelError.timedOut(.seconds(600)).failureKind == .timeout)
            #expect(CLIModelError.truncated("…").failureKind == .transport)
            #expect(CLIModelError.unparseable("prose").failureKind == .answer)
            #expect(CLIModelError.unparseable("prose").rawAnswer == "prose")
        }

        @Test func aCommandTheShellCannotFindIsALaunchFailure() {
            for status: Int32 in [126, 127] {
                #expect {
                    try checkedOutput(SubprocessOutput(stdout: Data(), stderr: Data("not found".utf8), status: status))
                } throws: { error in
                    guard case CLIModelError.launch = error else { return false }
                    return true
                }
            }
        }

        @Test func codexParseSurfacesTurnFailed() throws {
            let output = Data(
                """
                {"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000000"}
                {"type":"turn.started"}
                {"type":"turn.failed","error":{"message":"usage limit reached"}}

                """.utf8)
            #expect {
                try CodexLanguageModel.parse(output: output)
            } throws: { error in
                "\(error)".contains("usage limit reached")
            }
            #expect(throws: CLIModelError.self) {
                try CodexLanguageModel.parse(output: Data(#"{"type":"turn.started"}"#.utf8))
            }
        }
    }
#endif
