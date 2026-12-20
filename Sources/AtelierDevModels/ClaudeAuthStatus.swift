#if os(macOS)
    import Foundation

    /// `claude auth status --json`, the one source of the Claude account the studio's Claude calls bill to (decision
    /// 1181). It runs the `claude` the models run (`ATELIER_CLAUDE_PATH`, else `~/.local/bin/claude`, else the login
    /// shell's PATH) under the environment the models' calls get, without the API variables, so it names the login those
    /// calls use. Nothing here reads a CLI's credential or configuration files.
    public enum ClaudeAuthStatus {
        /// The arguments after the executable.
        public static let arguments = ["auth", "status", "--json"]

        /// How long the command may take before it is stopped: it answers from what the CLI already holds.
        public static let timeout: Duration = .seconds(20)

        /// What the command printed and how it exited; throws when it could not be started, was canceled or timed out.
        public static func run(
            runner: any SubprocessRunning = SystemSubprocess(timeout: timeout),
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) async throws -> SubprocessOutput {
            let childEnvironment = ClaudeCodeLanguageModel.environment(base: environment)
            return try await runner.run(
                executable: ClaudeCodeLanguageModel.executable(environment: childEnvironment), arguments: arguments,
                stdin: Data(), workingDirectory: FileManager.default.temporaryDirectory, environment: childEnvironment)
        }

        /// Whether `output` is the shell saying it could not find or run the command: exit 126 or 127 with nothing on
        /// standard output.
        public static func isMissingCLI(_ output: SubprocessOutput) -> Bool {
            (output.status == 126 || output.status == 127)
                && output.stdout.allSatisfy { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }
        }
    }
#endif
