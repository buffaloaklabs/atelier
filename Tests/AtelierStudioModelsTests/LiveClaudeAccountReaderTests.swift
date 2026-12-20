#if os(macOS)
    import AtelierDevModels
    import AtelierStudio
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioModels

    /// The live account reader over a recorded subprocess (decision 1181): it never runs the real `claude`, and each
    /// answer is made up.
    struct LiveClaudeAccountReaderTests {
        /// A subprocess that records what it was asked to run and answers `output`, or throws `error`.
        final class Recorded: SubprocessRunning {
            struct Call: Sendable {
                var executable: String
                var arguments: [String]
                var environment: [String: String]
            }
            let calls = Mutex<[Call]>([])
            let output: SubprocessOutput
            let error: (any Error)?

            init(
                _ output: SubprocessOutput = SubprocessOutput(stdout: Data(), stderr: Data(), status: 0),
                error: (any Error)? = nil
            ) {
                self.output = output
                self.error = error
            }

            func run(
                executable: String, arguments: [String], stdin: Data, workingDirectory: URL?,
                environment: [String: String]
            ) async throws -> SubprocessOutput {
                calls.withLock {
                    $0.append(Call(executable: executable, arguments: arguments, environment: environment))
                }
                if let error { throw error }
                return output
            }
        }

        static func output(_ text: String, status: Int32 = 0) -> SubprocessOutput {
            SubprocessOutput(stdout: Data(text.utf8), stderr: Data(), status: status)
        }

        static let environment = [
            "ATELIER_CLAUDE_PATH": "/made-up/bin/claude", "ANTHROPIC_API_KEY": "made-up-key", "HOME": "/made-up/home",
        ]

        @Test func itRunsAuthStatusThroughTheModelsClaudeWithoutTheAPIKey() async throws {
            let runner = Recorded(
                Self.output(#"{"loggedIn": true, "authMethod": "claude.ai", "email": "someone@example.com"}"#))
            let status = await LiveClaudeAccountReader(runner: runner, environment: Self.environment).read()
            #expect(
                status
                    == .signedIn(ClaudeAccount(loggedIn: true, authMethod: "claude.ai", email: "someone@example.com")))
            let call = try #require(runner.calls.withLock { $0.first })
            #expect(call.executable == "/made-up/bin/claude")
            #expect(call.arguments == ["auth", "status", "--json"])
            #expect(call.environment["ANTHROPIC_API_KEY"] == nil)
        }

        @Test func aSignedOutCLIIsSignedOutWhateverItsExit() async {
            let runner = Recorded(Self.output(#"{"loggedIn": false}"#, status: 1))
            #expect(await LiveClaudeAccountReader(runner: runner, environment: Self.environment).read() == .signedOut)
        }

        @Test func aMissingCLIIsNoCLI() async {
            let missing = Recorded(
                SubprocessOutput(stdout: Data(), stderr: Data("zsh: command not found: claude".utf8), status: 127))
            #expect(await LiveClaudeAccountReader(runner: missing, environment: Self.environment).read() == .noCLI)
            let unlaunchable = Recorded(error: CLIModelError.launch("no shell"))
            #expect(await LiveClaudeAccountReader(runner: unlaunchable, environment: Self.environment).read() == .noCLI)
        }

        @Test func anAnswerWithNoStatusOrNoneInTimeIsUnreadable() async {
            let garbled = Recorded(Self.output("Usage: claude [options]", status: 2))
            #expect(
                await LiveClaudeAccountReader(runner: garbled, environment: Self.environment).read()
                    == .unreadable("it exited 2 without a status"))
            let slow = Recorded(error: CLIModelError.timedOut(ClaudeAuthStatus.timeout))
            guard case .unreadable = await LiveClaudeAccountReader(runner: slow, environment: Self.environment).read()
            else {
                Issue.record("A timeout should be unreadable.")
                return
            }
        }
    }
#endif
