#if os(macOS)
    import AtelierDesigner
    import AtelierTestSupport
    import CoreGraphics
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierDevModels

    /// `AntigravityLanguageModel` over `FakeSubprocess` and over a stand-in `agy`, a shell script the test writes. No test
    /// runs the real `agy` (`AntigravityGuardTests`).
    struct AntigravityLanguageModelTests {
        private let scratch = URL(filePath: "/tmp/atelier-test-scratch")
        /// A model whose arguments are read and which never runs.
        private let idle = AntigravityLanguageModel(
            model: "gemini-4-neon-high", runner: FakeSubprocess(stdout: Data()), environment: [:])

        private func cliRequest(
            schema: String? = #"{"type":"object","properties":{"color":{"type":"string"}}}"#,
            reasoning: ContextOptions.ReasoningLevel? = nil
        ) -> CLIRequest {
            CLIRequest(
                instructions: "You name colors.", prompt: "Name a primary color.", images: [], schema: schema,
                reasoning: reasoning)
        }

        /// `agy`'s `stream-json` output for a result: the init event, then the result event with `result`'s fields.
        private func output(_ result: String) -> Data {
            Data(
                """
                {"event":"init","conversation_id":"c","init":{"model":"gemini-4-neon-high","agent":"atelier-answer"}}
                {"event":"result","result":{"conversation_id":"c",\(result)}}

                """.utf8)
        }

        private let structured =
            #""status":"SUCCESS","response":"{\"color\":\"blue\"}","structured_output":{"color":"blue"},"#
            + #""usage":{"input_tokens":1200,"output_tokens":9,"thinking_tokens":40,"cache_read_tokens":300,"#
            + #""total_tokens":1249}"#

        private func failure(_ stdout: Data, stderr: String = "", status: Int32 = 3) async -> CLIModelError? {
            let runner = FakeSubprocess(stdout: stdout, stderr: Data(stderr.utf8), status: status)
            let model = AntigravityLanguageModel(model: "gemini-4-neon-high", runner: runner, environment: [:])
            do {
                _ = try await model.run(cliRequest())
                return nil
            } catch {
                return error as? CLIModelError
            }
        }

        // MARK: Arguments and files

        @Test func argumentsRunTheToollessAgentInTheSandboxWithEveryResourceDenied() throws {
            let request = cliRequest()
            let arguments = idle.arguments(for: request, scratch: scratch)
            #expect(arguments.value(after: "--input-format") == "stream-json")
            #expect(arguments.value(after: "--output-format") == "stream-json")
            #expect(arguments.value(after: "--model") == "gemini-4-neon-high")
            #expect(arguments.value(after: "--agent") == "atelier-answer")
            #expect(arguments.contains("--sandbox"))
            #expect(arguments.contains("--disable-slash-commands"))
            #expect(arguments.value(after: "--json-schema") == scratch.appending(path: "schema.json").path())
            // `--print` takes the prompt as its value; the prompt goes on stdin instead.
            #expect(!arguments.contains("--print"))
            #expect(!arguments.contains("--dangerously-skip-permissions"))
            #expect(!arguments.contains("--effort"))
            #expect(arguments.allSatisfy { !$0.hasPrefix("-") || $0.hasPrefix("--") })

            let settingsText = try #require(arguments.value(after: "--settings"))
            let settings = try #require(
                try JSONSerialization.jsonObject(with: Data(settingsText.utf8)) as? [String: Any])
            #expect(settings["agentMode"] as? String == "")
            #expect(settings["toolPermission"] as? String == "strict")
            #expect(settings["allowNonWorkspaceAccess"] as? Bool == false)
            #expect(settings["enableTerminalSandbox"] as? Bool == true)
            let deny = (settings["permissions"] as? [String: Any])?["deny"] as? [String]
            #expect(deny == ["command(*)", "read_file(*)", "write_file(*)", "read_url(*)", "mcp(*)"])

            let plain = idle.arguments(for: cliRequest(schema: nil), scratch: scratch)
            #expect(!plain.contains("--json-schema"))
        }

        @Test func anEffortReplacesTheEffortInTheModelID() {
            let light = idle.arguments(for: cliRequest(reasoning: .light), scratch: scratch)
            #expect(light.value(after: "--model") == "gemini-4-neon")
            #expect(light.value(after: "--effort") == "low")
            #expect(AntigravityLanguageModel.withoutEffort("gemini-4-hydrogen-xhigh") == "gemini-4-hydrogen")
            #expect(AntigravityLanguageModel.withoutEffort("gemini-4-carbon") == "gemini-4-carbon")
        }

        /// A medium model ID reaches `agy` as it is, its effort in the ID and no `--effort` (decision 729).
        @Test func aMediumModelIDPassesThroughWithItsEffort() {
            let medium = AntigravityLanguageModel(
                model: "gemini-4-neon-medium", runner: FakeSubprocess(stdout: Data()), environment: [:])
            let arguments = medium.arguments(for: cliRequest(), scratch: scratch)
            #expect(arguments.value(after: "--model") == "gemini-4-neon-medium")
            #expect(!arguments.contains("--effort"))
            #expect(AntigravityLanguageModel.withoutEffort("gemini-4-neon-medium") == "gemini-4-neon")
        }

        @Test func aCallWritesTheAgentAndSchemaAndSendsThePromptOnStdin() async throws {
            let runner = FakeSubprocess(stdout: output(structured))
            let model = AntigravityLanguageModel(model: "gemini-4-neon-high", runner: runner, environment: [:])
            let request = cliRequest()
            let result = try await model.run(request)
            #expect(result.text == #"{"color":"blue"}"#)

            let call = try #require(runner.calls.first)
            let directory = try #require(call.workingDirectory)
            // Only the schema among the files, and no project files; the stand-in test checks the agent's folder.
            #expect(Set(call.files.keys) == ["schema.json"])
            #expect(call.files["schema.json"] == Data(LenientSchema.lenient(try #require(request.schema)).utf8))
            #expect(!FileManager.default.fileExists(atPath: directory.path))

            let message = try #require(try JSONSerialization.jsonObject(with: call.stdin) as? [String: Any])
            #expect(message["event"] as? String == "user")
            #expect((message["message"] as? [String: Any])?["content"] as? String == "Name a primary color.")
            #expect(call.stdin.last == 0x0A)
        }

        @Test func theAgentCarriesTheInstructionsAndOptsOutOfToolsAndDefaults() {
            let definition = AntigravityLanguageModel.agentDefinition(instructions: "You name colors.")
            let lines = definition.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            #expect(lines.first == "---")
            for line in [
                "name: atelier-answer", "excludeDefaultComponents: true", "tools: [finish]", "skills: []", "rules: []",
                "agents: []", "plugins: []",
            ] {
                #expect(lines.contains(line), "\(line)")
            }
            let close = lines.dropFirst().firstIndex(of: "---")
            #expect(close.map { lines[$0 + 1] } == "You name colors.")
            #expect(
                AntigravityLanguageModel.agentDefinition(instructions: "").contains("You are a helpful assistant."))
        }

        /// The prompt ends with the schema `finish` checks, so the model answers in its names (decision 728).
        @Test func theAgentsPromptEndsWithTheSchema() {
            let schema = #"{"properties":{"color":{"type":["string","null"]}},"type":"object"}"#
            let definition = AntigravityLanguageModel.agentDefinition(instructions: "You name colors.", schema: schema)
            #expect(definition.contains("You name colors.\n\nAnswer by calling `finish` once"))
            #expect(definition.hasSuffix("```json\n\(schema)\n```\n"))
            #expect(!AntigravityLanguageModel.agentDefinition(instructions: "You name colors.").contains("```json"))
        }

        @Test func imagesAreRefusedBeforeTheCLIRuns() async throws {
            let runner = FakeSubprocess(stdout: output(structured))
            let model = AntigravityLanguageModel(model: "gemini-4-neon-high", runner: runner, environment: [:])
            #expect(!model.capabilities.contains(.vision))
            #expect(model.capabilities.contains(.guidedGeneration))
            let context = try #require(
                CGContext(
                    data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            var request = cliRequest()
            request.images = [try #require(context.makeImage())]
            await #expect {
                _ = try await model.run(request)
            } throws: { error in
                (error as? CLIModelError)?.precedesModelCall == true
            }
            #expect(runner.calls.isEmpty)
        }

        @Test func theChildEnvironmentDropsTheGoogleAPIVariables() async throws {
            let parent = [
                "PATH": "/usr/bin:/bin", "HOME": "/home/tester", "GEMINI_API_KEY": "gemini-test",
                "GOOGLE_API_KEY": "google-test", "AGY_ADC_AUTH": "1", "GOOGLE_GENAI_USE_VERTEXAI": "true",
            ]
            let environment = AntigravityLanguageModel.environment(base: parent)
            #expect(environment == ["PATH": "/usr/bin:/bin", "HOME": "/home/tester"])

            let runner = FakeSubprocess(stdout: output(structured))
            let model = AntigravityLanguageModel(model: "gemini-4-neon-high", runner: runner, environment: parent)
            _ = try await model.run(cliRequest())
            #expect(runner.calls.first?.environment == environment)
            #expect(runner.calls.first?.executable == "agy")
        }

        @Test func theExecutableHonorsTheOverride() {
            #expect(AntigravityLanguageModel.executable(environment: ["ATELIER_AGY_PATH": "/opt/agy"]) == "/opt/agy")
            #expect(AntigravityLanguageModel.executable(environment: ["ATELIER_AGY_PATH": ""]) == "agy")
        }

        // MARK: Parsing

        @Test func parseReadsStructuredOutputAndUsage() throws {
            let result = try AntigravityLanguageModel.parse(output: output(structured), schemaRequested: true)
            #expect(result.text == #"{"color":"blue"}"#)
            // `input_tokens` leaves out the cached tokens.
            #expect(result.inputTokens == 1500)
            #expect(result.cachedInputTokens == 300)
            #expect(result.outputTokens == 9)
            #expect(result.reasoningTokens == 40)
        }

        /// A long call's cached tokens can outnumber its uncached ones, which FoundationModels traps on if they are
        /// reported as the total; the design call that found it crashed (decision 716).
        @Test func moreCachedThanUncachedTokensReachASession() async throws {
            let result =
                #""status":"SUCCESS","response":"","structured_output":{"color":"red"},"#
                + #""usage":{"input_tokens":100,"cache_read_tokens":300,"output_tokens":9}"#
            let model = AntigravityLanguageModel(
                model: "gemini-4-neon-high", runner: FakeSubprocess(stdout: output(result)), environment: [:])
            let response = try await LanguageModelSession(model: model).respond(
                to: "Name a primary color.", generating: PrimaryColor.self)
            #expect(response.content.color == "red")
            #expect(response.usage.input.totalTokenCount == 400)
            #expect(response.usage.input.cachedTokenCount == 300)
        }

        @Test func aJSONResponseStandsInForMissingStructuredOutput() throws {
            let bare = output(#""status":"SUCCESS","response":" {\"color\":\"red\"}\n""#)
            #expect(try AntigravityLanguageModel.parse(output: bare, schemaRequested: true).text == #"{"color":"red"}"#)
            let fenced = output(#""status":"SUCCESS","response":"```json\n{\"color\":\"red\"}\n```""#)
            #expect(
                try AntigravityLanguageModel.parse(output: fenced, schemaRequested: true).text == #"{"color":"red"}"#)
        }

        /// A `structured_output` that is no object or array leaves the response to answer, and must not end the process
        /// (decision 1673).
        @Test(arguments: ["null", #""text""#, "3", "true"])
        func aStructuredOutputThatIsNoObjectIsPassedOver(value: String) throws {
            let answered = output(
                #""status":"SUCCESS","response":"{\"color\":\"red\"}","structured_output":"# + value)
            #expect(
                try AntigravityLanguageModel.parse(output: answered, schemaRequested: true).text == #"{"color":"red"}"#)
            let prose = output(#""status":"SUCCESS","response":"Red.","structured_output":"# + value)
            #expect {
                try AntigravityLanguageModel.parse(output: prose, schemaRequested: true)
            } throws: { error in
                guard case CLIModelError.unparseable("Red.") = error else { return false }
                return true
            }
        }

        @Test func proseWhenASchemaWasRequestedIsTheModelsAnswer() throws {
            let prose = output(#""status":"SUCCESS","response":"Blue is a primary color.""#)
            #expect(try AntigravityLanguageModel.parse(output: prose).text == "Blue is a primary color.")
            #expect {
                try AntigravityLanguageModel.parse(output: prose, schemaRequested: true)
            } throws: { error in
                (error as? CLIModelError)?.failureKind == .answer
                    && (error as? CLIModelError)?.rawAnswer == "Blue is a primary color."
            }
        }

        @Test func outputWithNoResultEventIsATruncatedStream() throws {
            let initOnly = Data(#"{"event":"init","conversation_id":"c","init":{}}"#.utf8)
            #expect {
                try AntigravityLanguageModel.parse(output: initOnly)
            } throws: { error in
                guard case CLIModelError.truncated = error else { return false }
                return true
            }
        }

        // MARK: Failures

        @Test func failedResultsAreClassifiedDespiteTheExitStatus() async throws {
            let cases: [(String, String, GenerationRecord.Failure.Kind)] = [
                // What `agy` reported when the plan's quota was reached in an eval run (decision 717).
                (
                    #""status":"ERROR","error":"Individual quota reached. Please upgrade your subscription to increase your limit.""#,
                    "", .limit
                ),
                // A full disk is not a usage limit.
                (#""status":"ERROR","error":"write failed: disc quota exceeded""#, "", .transport),
                // `agy` 1.5.29's own words for a spent quota, from its binary.
                (#""status":"ERROR","error":"You have exhausted your quota on this model.""#, "", .limit),
                (#""status":"ERROR","error":"model request failed""#, "NON_RETRYABLE_QUOTA_EXCEEDED\n", .limit),
                // What `agy` 1.5.29 printed for a model ID it does not know.
                (
                    #""status":"ERROR","error":"invalid model selection (--model \"gemini-9\" --effort \"\"): model gemini-9 is not recognized as a known model or custom model in settings""#,
                    "", .setup
                ),
                (
                    #""status":"ERROR","error":"model request failed""#,
                    #"AGY_ERROR: {"short_error":"unauthenticated","http_status":401}"# + "\n", .setup
                ),
                (
                    #""status":"ERROR","error":"model request failed""#,
                    #"AGY_ERROR: {"short_error":"overloaded","http_status":503,"retryable":true}"# + "\n", .transport
                ),
                // A turn cut short reports a reason even when its status reads `SUCCESS`.
                (#""status":"SUCCESS","response":"{\"col","finished_reason":"interrupted""#, "", .transport),
            ]
            for (result, stderr, kind) in cases {
                let error = try #require(await failure(output(result), stderr: stderr), "\(result)")
                #expect(error.failureKind == kind, "\(result)")
            }
            let limit = try #require(
                await failure(output(#""status":"ERROR","error":"You have exhausted your quota on this model.""#)))
            #expect(limit.precedesModelCall)
            let status = try #require(
                await failure(
                    output(#""status":"ERROR","error":"overloaded""#),
                    stderr: #"AGY_ERROR: {"http_status":503}"#))
            #expect("\(status)".contains("HTTP status 503"))
        }

        @Test func failuresBeforeAnyEventAreClassifiedFromStderr() async throws {
            let flag = try #require(
                await failure(
                    Data(), stderr: "flags provided but not defined: -json-schema\nUsage of agy:\n", status: 2))
            #expect(flag.failureKind == .setup)
            #expect(flag.precedesModelCall)
            let schema = try #require(
                await failure(
                    Data(), stderr: #"Error: invalid --json-schema: schema root "type" must be "object", got string"#,
                    status: 1))
            #expect(schema.failureKind == .setup)
            let quota = try #require(
                await failure(Data(), stderr: "You have exhausted your quota on this model.\n", status: 3))
            #expect(quota.failureKind == .limit)
            let other = try #require(await failure(Data(), stderr: "error: connection reset\n", status: 3))
            #expect(other.failureKind == .transport)
        }

        // MARK: A stand-in agy

        /// The full path: `ModelRegistry`'s descriptor, a session with guided generation, and `SystemSubprocess` running
        /// a stand-in `agy` through the login shell. The stand-in checks its working directory holds the agent, echoes
        /// the prompt it read on stdin into a file, and prints a result.
        @Test func aSessionRunsThroughAStandInAgy() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-agy-test-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appending(path: "agy")
            let body = #"""
                #!/bin/sh
                test -f .agents/agents/atelier-answer.md || { echo "no agent" >&2; exit 9; }
                cat > "$ATELIER_STAND_IN_DIR/stdin"
                printf '%s\n' "$*" > "$ATELIER_STAND_IN_DIR/arguments"
                echo '{"event":"init","conversation_id":"c","init":{}}'
                echo '{"event":"result","result":{"status":"SUCCESS","response":"{\"color\":\"yellow\"}","structured_output":{"color":"yellow"},"usage":{"input_tokens":50,"output_tokens":4}}}'
                """#
            try Data(body.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let environment = [
                "PATH": "/usr/bin:/bin", "HOME": directory.path, "ATELIER_AGY_PATH": script.path,
                "ATELIER_STAND_IN_DIR": directory.path,
            ]
            let descriptor = try ModelRegistry.descriptor(named: "antigravity:gemini-4-neon-high", environment: [:])
            #expect(descriptor.billing == .subscription)
            let registered = try #require(try descriptor.make() as? AntigravityLanguageModel)
            let model = AntigravityLanguageModel(model: registered.model, environment: environment)

            let session = LanguageModelSession(model: model, instructions: "You name colors.")
            let response = try await session.respond(to: "Name a primary color.", generating: PrimaryColor.self)
            #expect(response.content.color == "yellow")
            #expect(response.usage.input.totalTokenCount == 50)
            let stdin = try String(contentsOf: directory.appending(path: "stdin"), encoding: .utf8)
            #expect(stdin.contains("Name a primary color."))
            let arguments = try String(contentsOf: directory.appending(path: "arguments"), encoding: .utf8)
            #expect(arguments.contains("--model gemini-4-neon-high --agent atelier-answer --sandbox"))
        }
    }

    /// No test runs the real `agy`, `claude` or `codex` (decision 2052): every model over one that a test builds is given
    /// a runner of the test's own, or an environment in a file that sets the CLI's variable, such as `ATELIER_AGY_PATH`,
    /// to a stand-in, since the default runner and environment would run the installed CLI and spend a call of the
    /// owner's plan.
    struct AntigravityGuardTests {
        /// Each CLI's model and the variable that points it at a stand-in.
        static let models = [
            "ClaudeCodeLanguageModel": "ATELIER_CLAUDE_PATH", "CodexLanguageModel": "ATELIER_CODEX_PATH",
            "AntigravityLanguageModel": "ATELIER_AGY_PATH",
        ]

        private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent()

        /// Each `model` made in `text` that could run the installed CLI. A runner of the test's own runs no process; the
        /// system's, given or by default, needs an environment in a file that names the CLI's variable.
        static func madeForReal(_ model: String, in text: String) -> [String] {
            guard text.contains(model), let variable = models[model] else { return [] }
            let source = SwiftSource(text)
            return (source.calls(to: model) + source.calls(to: model + ".init")).filter { call in
                let hasItsOwnRunner =
                    call.arguments.contains("runner:") && !call.arguments.contains("System" + "Subprocess")
                let hasAStandInCLI = call.arguments.contains("environment:") && text.contains(variable)
                return !hasItsOwnRunner && !hasAStandInCLI
            }.map { "line \($0.line): \(model)(\($0.arguments.prefix(60)))" }
        }

        private static func madeForReal(_ model: String) throws -> [String] {
            try SwiftSource.files(under: testsRoot).flatMap { path, text in
                madeForReal(model, in: text).map { "\(path) \($0)" }
            }
        }

        @Test func noTestRunsTheRealAgy() throws {
            let found = try Self.madeForReal("AntigravityLanguageModel")
            #expect(found.isEmpty, "\(found)")
        }

        @Test func noTestRunsTheRealClaudeOrCodex() throws {
            let found = try Self.madeForReal("ClaudeCodeLanguageModel") + Self.madeForReal("CodexLanguageModel")
            #expect(found.isEmpty, "\(found)")
        }

        /// A registry's descriptor makes a model over the system's processes, so the environment it is given decides
        /// which CLI it would run: none reads the test process's own.
        @Test func noTestMakesARegistryModelFromTheProcesssEnvironment() throws {
            // The plugin end-to-end test resolves `stand-in` alone (`noSuggestionsCommandTestResolvesARealModel`).
            let standInAlone = #"guard name == "stand-in""#
            let found = try SwiftSource.files(under: Self.testsRoot).flatMap { path, text -> [String] in
                guard text.contains("ModelRegistry.descriptor"), !text.contains(standInAlone) else { return [] }
                return SwiftSource(text).calls(to: "ModelRegistry.descriptor")
                    .filter { !$0.arguments.contains("environment:") }.map { "\(path) line \($0.line)" }
            }
            #expect(found.isEmpty, "\(found)")
        }

        @Test(arguments: AntigravityGuardTests.models.keys.sorted())
        func theGuardTellsAStandInFromTheRealCLI(model: String) throws {
            let variable = try #require(Self.models[model])
            func isReal(_ arguments: String, _ rest: String = "") -> Bool {
                !Self.madeForReal(model, in: "let model = \(model)(\(arguments))\n\(rest)").isEmpty
            }
            let named = "let cli = [\"\(variable)\": path]"
            let system = "System" + "Subprocess()"
            #expect(isReal(#"model: "made-up""#))
            #expect(isReal(#"model: "made-up""#, named))
            #expect(isReal(#"model: name("made-up"), environment: cli"#))
            #expect(isReal("model: name, runner: \(system)", named))
            #expect(isReal("model: name, runner: \(system), environment: cli"))
            #expect(!isReal(#"model: name("made-up"), environment: cli"#, named))
            #expect(!isReal("model: name, runner: \(system), environment: cli", named))
            #expect(!isReal("model: name, runner: FakeSubprocess(stdout: Data())"))
        }
    }
#endif
