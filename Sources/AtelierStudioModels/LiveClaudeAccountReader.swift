#if os(macOS)
    import AtelierDevModels
    import AtelierStudio
    import Foundation

    /// Settings' Claude account read live (decision 1181): `claude auth status --json` through `ClaudeAuthStatus`, the
    /// `claude` the models run and its environment, with a timeout. The account is never logged or written anywhere.
    public struct LiveClaudeAccountReader: ClaudeAccountReading {
        let runner: any SubprocessRunning
        let environment: [String: String]

        public init(
            runner: any SubprocessRunning = SystemSubprocess(timeout: ClaudeAuthStatus.timeout),
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) {
            self.runner = runner
            self.environment = environment
        }

        public func read() async -> ClaudeAccountStatus {
            let output: SubprocessOutput
            do {
                output = try await ClaudeAuthStatus.run(runner: runner, environment: environment)
            } catch CLIModelError.timedOut {
                return .unreadable("it did not answer within \(ClaudeAuthStatus.timeout)")
            } catch {
                return .noCLI
            }
            return Self.status(of: output)
        }

        /// The status `output` says: the account when it is signed in, signed out when it says so, no CLI when the
        /// shell could not run it, and otherwise unreadable with its exit status. A signed-out CLI may exit non-zero and
        /// still print its JSON, so the JSON is read whatever the exit.
        static func status(of output: SubprocessOutput) -> ClaudeAccountStatus {
            if ClaudeAuthStatus.isMissingCLI(output) { return .noCLI }
            guard let account = ClaudeAccount.parse(output.stdout) else {
                return .unreadable("it exited \(output.status) without a status")
            }
            guard account.loggedIn != false else { return .signedOut }
            return .signedIn(account)
        }
    }
#endif
