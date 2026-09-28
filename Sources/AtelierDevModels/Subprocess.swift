#if os(macOS)
    import Foundation

    /// What a finished subprocess wrote and how it exited.
    public struct SubprocessOutput: Sendable, Equatable {
        public var stdout: Data
        public var stderr: Data
        public var status: Int32

        public init(stdout: Data, stderr: Data, status: Int32) {
            self.stdout = stdout
            self.stderr = stderr
            self.status = status
        }
    }

    /// Runs a command to completion. The CLI-backed models take one so tests can inject recorded output.
    public protocol SubprocessRunning: Sendable {
        /// Runs `executable` with `arguments`, writes `stdin` to it and closes it, and waits for it to exit. A non-zero
        /// exit is returned, not thrown; only a failure to launch throws.
        func run(
            executable: String,
            arguments: [String],
            stdin: Data,
            workingDirectory: URL?,
            environment: [String: String]
        ) async throws -> SubprocessOutput
    }

    /// Runs commands through a login shell, so a bare name resolves on the user's PATH even when this process was
    /// launched from the GUI and did not inherit it.
    public struct SystemSubprocess: SubprocessRunning {
        public init() {}

        public func run(
            executable: String,
            arguments: [String],
            stdin: Data,
            workingDirectory: URL?,
            environment: [String: String]
        ) async throws -> SubprocessOutput {
            try await Task.detached {
                let process = Process()
                process.executableURL = URL(filePath: "/bin/zsh")
                // `exec "$0" "$@"` runs the tool with its arguments passed through untouched by the shell.
                process.arguments = ["--login", "-c", #"exec "$0" "$@""#, executable] + arguments
                process.currentDirectoryURL = workingDirectory
                process.environment = environment
                let input = Pipe()
                let output = Pipe()
                let errors = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors
                do {
                    try process.run()
                } catch {
                    throw CLIModelError.launch(String(describing: error))
                }
                // Drain both pipes concurrently so a full pipe cannot stall the child while stdin is written.
                let stderrTask = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }
                let stdoutTask = Task.detached { output.fileHandleForReading.readDataToEndOfFile() }
                // A child that exits without reading its input must not kill this process with SIGPIPE.
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? input.fileHandleForWriting.write(contentsOf: stdin)
                try? input.fileHandleForWriting.close()
                let stdout = await stdoutTask.value
                let stderr = await stderrTask.value
                process.waitUntilExit()
                return SubprocessOutput(stdout: stdout, stderr: stderr, status: process.terminationStatus)
            }.value
        }
    }

    /// Where a CLI is found: `ATELIER_<NAME>_PATH` when set, else `preferred` when it is executable, else the bare
    /// name for the login shell to find.
    func resolveExecutable(_ name: String, preferred: String? = nil, environment: [String: String]) -> String {
        if let override = environment["ATELIER_\(name.uppercased())_PATH"], !override.isEmpty { return override }
        if let preferred, FileManager.default.isExecutableFile(atPath: preferred) { return preferred }
        return name
    }

    /// The output of a finished CLI call, or the error it exited with.
    func checkedOutput(_ output: SubprocessOutput) throws -> Data {
        guard output.status == 0 else {
            let detail =
                String(decoding: output.stderr, as: UTF8.self)
                + String(decoding: output.stdout.suffix(1500), as: UTF8.self)
            throw CLIModelError.failed(status: output.status, stderr: detail)
        }
        return output.stdout
    }

    /// Each line of `output` that parses as a JSON object.
    func jsonEvents(in output: Data) -> [[String: Any]] {
        output.split(separator: 0x0A).compactMap { line in
            try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
        }
    }
#endif
