#if os(macOS)
    import AtelierDesigner
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierDevModels

    /// How a CLI call that fails is classified, through `run` with the exit status the CLI gives: the installed `claude`
    /// exits 1 on every error result, so classification must read the output before the exit status.
    struct CLIFailureTests {
        private let request = CLIRequest(
            instructions: "You lay out rooms.", prompt: "Lay out the room.", images: [],
            schema: #"{"type":"object","properties":{"color":{"type":"string"}}}"#, reasoning: nil)

        /// The error `run` throws for a CLI that prints `stdout` and `stderr` and exits with `status`.
        private func claudeFailure(_ stdout: String, stderr: String = "", status: Int32) async -> CLIModelError? {
            let runner = FakeSubprocess(stdout: Data(stdout.utf8), stderr: Data(stderr.utf8), status: status)
            let model = ClaudeCodeLanguageModel(model: "claude-sonnet-5", runner: runner, environment: [:])
            do {
                _ = try await model.run(request)
                return nil
            } catch {
                return error as? CLIModelError
            }
        }

        private func codexFailure(_ stdout: String, stderr: String = "", status: Int32) async -> CLIModelError? {
            let runner = FakeSubprocess(stdout: Data(stdout.utf8), stderr: Data(stderr.utf8), status: status)
            let model = CodexLanguageModel(model: "gpt-6-astra", runner: runner, environment: [:])
            do {
                _ = try await model.run(request)
                return nil
            } catch {
                return error as? CLIModelError
            }
        }

        private let claudeInit = #"{"type":"system","subtype":"init"}"#

        @Test func claudeErrorResultsAreClassifiedDespiteExitStatus1() async throws {
            let cases: [(String, GenerationRecord.Failure.Kind)] = [
                (
                    #"{"type":"result","subtype":"error_max_structured_output_retries","is_error":true,"result":"Failed to provide valid structured output after 5 attempts"}"#,
                    .answer
                ),
                (#"{"type":"result","subtype":"success","is_error":true,"result":"Prompt is too long"}"#, .setup),
                (
                    #"{"type":"result","subtype":"success","is_error":true,"result":"Invalid API key · Please run /login"}"#,
                    .setup
                ),
                (
                    #"{"type":"result","subtype":"success","is_error":true,"api_error_status":404,"result":"API Error: 404 {\"type\":\"error\",\"error\":{\"type\":\"not_found_error\",\"message\":\"model: claude-nonexistent\"}}"}"#,
                    .setup
                ),
                // An `error_*` result carries `errors` and no `result`.
                (
                    #"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["API Error: 529 overloaded"]}"#,
                    .transport
                ),
            ]
            for (result, kind) in cases {
                let error = try #require(await claudeFailure(claudeInit + "\n" + result + "\n", status: 1), "\(result)")
                #expect(error.failureKind == kind, "\(result)")
                guard case .reported = error else {
                    Issue.record("expected a reported error, got \(error)")
                    continue
                }
            }
        }

        @Test func claudeAPIErrorStatusDecidesTheKind() async throws {
            let cases: [(Int, GenerationRecord.Failure.Kind)] = [
                (401, .setup), (403, .setup), (404, .setup), (429, .transport), (500, .transport), (529, .transport),
            ]
            for (status, kind) in cases {
                let result =
                    #"{"type":"result","subtype":"success","is_error":true,"api_error_status":"# + "\(status)"
                    + #","result":"API Error: something went wrong"}"#
                let error = try #require(await claudeFailure(claudeInit + "\n" + result + "\n", status: 1))
                #expect(error.failureKind == kind, "\(status)")
            }
        }

        @Test func claudeErrorsArrayIsReadForTheMessage() async throws {
            let result =
                #"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["Prompt is too long"]}"#
            let error = try #require(await claudeFailure(claudeInit + "\n" + result + "\n", status: 1))
            #expect(error.failureKind == .setup)
            #expect(error.description.contains("Prompt is too long"))
        }

        @Test func setupWordsInTheModelsOwnTextAreNotSetup() async throws {
            // stdout holds the model's text; only stderr and error-carrying events are read for setup wording.
            let chatter =
                #"{"type":"assistant","message":{"content":[{"type":"text","text":"You are not logged in to the "#
                + #"model: claude-x may not exist or you may not have access"}]}}"#
            let error = try #require(
                await claudeFailure(claudeInit + "\n" + chatter + "\n", stderr: "killed", status: 1))
            #expect(error.failureKind == .transport)
            let codexChatter =
                #"{"type":"item.completed","item":{"type":"agent_message","text":"Not logged in? Invalid API key"}}"#
            let codex = try #require(await codexFailure(codexChatter + "\n", stderr: "killed", status: 1))
            #expect(codex.failureKind == .transport)
        }

        @Test func broadWordsAloneAreNotSetup() {
            for message in [
                "Unauthorized", "The file does not exist", "unknown model output", "invalid model response",
                "403 Forbidden", "stream closed: too many tokens in flight",
            ] {
                #expect(CLIModelError.classify(subtype: nil, message: message) == .transport, "\(message)")
            }
        }

        @Test func codexFailedTurnsAreClassifiedDespiteExitStatus1() async throws {
            let cases: [(String, GenerationRecord.Failure.Kind)] = [
                (
                    #"{"type":"turn.failed","error":{"message":"Your input exceeds the context window of this model. Please adjust your input and try again."}}"#,
                    .setup
                ),
                (
                    #"{"type":"turn.failed","error":{"message":"Rate limit reached for gpt-6-astra. Please try again in 20s."}}"#,
                    .transport
                ),
                (#"{"type":"error","message":"stream disconnected before completion"}"#, .transport),
                (#"{"type":"error","message":"unexpected status 401 Unauthorized: Not logged in"}"#, .setup),
            ]
            for (event, kind) in cases {
                let stdout = #"{"type":"thread.started"}"# + "\n" + #"{"type":"turn.started"}"# + "\n" + event + "\n"
                let error = try #require(await codexFailure(stdout, status: 1), "\(event)")
                #expect(error.failureKind == kind, "\(event)")
            }
        }

        @Test func exitStatus1WithNoTerminalEventIsATransportFailure() async throws {
            for stdout in ["", claudeInit + "\n"] {
                let error = try #require(await claudeFailure(stdout, stderr: "killed", status: 1))
                #expect(error.failureKind == .transport, "\(stdout)")
            }
            for stdout in ["", #"{"type":"turn.started"}"# + "\n"] {
                let error = try #require(await codexFailure(stdout, stderr: "killed", status: 1))
                #expect(error.failureKind == .transport, "\(stdout)")
            }
        }

        @Test func aCompletedAnswerIsReadEvenWhenTheExitStatusIsNotZero() async throws {
            let runner = FakeSubprocess(stdout: try recording("claude-code-structured"), status: 1)
            let model = ClaudeCodeLanguageModel(model: "claude-sonnet-5", runner: runner, environment: [:])
            #expect(try await model.run(request).text == #"{"color":"Blue"}"#)
        }

        @Test func exit127IsALaunchFailureOnlyWhenTheCLIPrintedNoEvents() async throws {
            let missing = try #require(await claudeFailure("", stderr: "zsh: no such file or directory", status: 127))
            guard case .launch = missing else {
                Issue.record("expected launch, got \(missing)")
                return
            }
            #expect(missing.precedesModelCall)
            // The CLI printed events, so it ran and a request may have been sent: not a launch failure.
            let ran = try #require(await claudeFailure(claudeInit + "\n", stderr: "exit 127", status: 127))
            #expect(!ran.precedesModelCall)
            #expect(ran.failureKind == .transport)
        }

        @Test func authenticationAndUnknownModelMessagesOnStderrAreSetup() async throws {
            let loggedOut = try #require(
                await claudeFailure("", stderr: "Invalid API key · Please run /login", status: 1))
            #expect(loggedOut.failureKind == .setup)
            let unknown = try #require(
                await codexFailure(
                    "", stderr: "Error: model 'gpt-9' does not exist or you do not have access to it", status: 1))
            #expect(unknown.failureKind == .setup)
        }

        @Test func aUsageLimitIsItsOwnKindAndDidNoModelWork() async throws {
            let limit = "You've hit your usage limit. … try again at 8:00 PM."
            let events = [
                #"{"type":"thread.started","thread_id":"t"}"#, #"{"type":"turn.started"}"#,
                #"{"type":"error","message":"\#(limit)"}"#, #"{"type":"turn.failed","error":{"message":"\#(limit)"}}"#,
            ]
            let codex = try #require(await codexFailure(events.joined(separator: "\n") + "\n", status: 1))
            #expect(codex.failureKind == .limit)
            #expect(codex.precedesModelCall)
            #expect("\(codex)".contains("8:00 PM"))
            // Codex's wording is matched on stderr too.
            let codexStderr = try #require(await codexFailure("", stderr: limit, status: 1))
            #expect(codexStderr.failureKind == .limit)

            // Claude's is matched only in an event that carries an error, never on stderr.
            let claudeEvent =
                #"{"type":"result","subtype":"success","is_error":true,"result":"Claude AI usage limit reached|1790000000"}"#
            let claude = try #require(await claudeFailure(claudeInit + "\n" + claudeEvent + "\n", status: 1))
            #expect(claude.failureKind == .limit)
            let claudeStderr = try #require(await claudeFailure("", stderr: "Claude AI usage limit reached", status: 1))
            #expect(claudeStderr.failureKind == .transport)
        }

        /// The wordings the installed `claude` holds, none of them seen arriving in a call (decision 1995).
        @Test(arguments: [
            "You've hit your session limit · resets 8pm", "You’ve hit your session limit · resets 8pm",
            "You've hit your monthly spend limit. See Usage in Settings or switch models to continue this chat.",
            "You've hit your limit · resets 8pm", "You've hit your usage limit",
            "You've reached your Fable limit for this week. Switch models?", "You've reached your Opus 5.6 limit",
            "You're out of usage credits. Run /usage-credits to keep using Claude Code", "You're out of extra usage",
            "Your organization is out of usage credits. Contact your admin to add more.",
            "Your org is out of usage · contact your admin", "spend limit reached · resets Monday",
        ])
        func everyClaudeLimitWordingStopsTheModel(message: String) async throws {
            for status in ["", #""api_error_status":429,"#] {
                let event =
                    #"{"type":"result","subtype":"success","is_error":true,\#(status)"result":"\#(message)"}"#
                let error = try #require(await claudeFailure(claudeInit + "\n" + event + "\n", status: 1))
                #expect(error.failureKind == .limit, "\(event)")
                #expect(error.precedesModelCall, "\(event)")
            }
        }

        /// A rate limit passes in seconds, and a limit in another sentence is not the one that was reached.
        @Test(arguments: [
            "Rate limit reached for claude-sonnet-5. Please try again in 20s.",
            "You've hit your rate limit. Please try again in 20s.",
            "The upload may have reached your organization. The size limit is 20 MB.",
        ])
        func aPassingClaudeLimitStaysATransportFailure(message: String) async throws {
            let event =
                #"{"type":"result","subtype":"success","is_error":true,"api_error_status":429,"result":"\#(message)"}"#
            let error = try #require(await claudeFailure(claudeInit + "\n" + event + "\n", status: 1))
            #expect(error.failureKind == .transport)
        }

        /// An answer that only talks of a limit is an answer.
        @Test func aClaudeAnswerThatNamesALimitIsNoLimit() async throws {
            let event =
                #"{"type":"result","subtype":"success","is_error":false,"result":"You've hit your session limit"}"#
            let error = try #require(await claudeFailure(claudeInit + "\n" + event + "\n", status: 0))
            #expect(error.failureKind == .answer)
        }

        /// A CLI too old to know a flag stops before it starts a session: no event, a usage error on stderr.
        @Test func aCLIThatRejectsAnArgumentNeverReachedTheModel() async throws {
            let claude = try #require(
                await claudeFailure("", stderr: "error: unknown option '--json-schema'\n", status: 1))
            let codex = try #require(
                await codexFailure(
                    "",
                    stderr: "error: unexpected argument '--output-schema' found\n\nUsage: codex exec [OPTIONS]\n",
                    status: 2))
            for error in [claude, codex] {
                #expect(error.failureKind == .setup, "\(error)")
                #expect(error.precedesModelCall, "\(error)")
            }
            // Once the CLI has started a session, the same words on stderr are not taken for a usage error.
            let started = try #require(
                await claudeFailure(claudeInit + "\n", stderr: "error: unknown option '--json-schema'\n", status: 1))
            #expect(!started.precedesModelCall)
        }
    }
#endif
