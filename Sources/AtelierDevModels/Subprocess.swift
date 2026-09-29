#if os(macOS)
    import Foundation
    import Synchronization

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
        /// exit is returned, not thrown; a failure to launch, cancellation and a timeout throw.
        func run(
            executable: String,
            arguments: [String],
            stdin: Data,
            workingDirectory: URL?,
            environment: [String: String]
        ) async throws -> SubprocessOutput
    }

    /// Runs commands through a login shell, so a bare name resolves on the user's PATH even when this process was
    /// launched from the GUI and did not inherit it. The shell unsets the API-key variables before it runs the command
    /// (see `script`), so a startup file cannot put them back.
    ///
    /// No call blocks a thread of Swift's cooperative pool: output is read by dispatch-source handlers, stdin is
    /// written on a dispatch queue, and exit is observed through the process's termination handler. Canceling the
    /// calling task terminates the child and throws `CancellationError`; a call that runs longer than `timeout`
    /// terminates the child and throws `CLIModelError.timedOut`. Terminating signals the child's whole process group
    /// (the child leads its own), so helpers the CLI started end too; whatever ignores SIGTERM gets SIGKILL five
    /// seconds later. A stopped call returns as soon as the child exits, even if a grandchild still holds its output
    /// pipes open. A call whose child exited on its own returns what it wrote once both pipes close, or `pipeGrace`
    /// after the exit if a helper still holds them, terminating what is left of its process group; a timeout that
    /// comes after the exit does not turn the finished call into a timeout.
    public struct SystemSubprocess: SubprocessRunning {
        public var timeout: Duration
        /// The shell that runs each command; tests point it at a missing file to make launches fail.
        let shell: URL
        /// How long a call whose child has exited waits for its output pipes to close.
        let pipeGrace: Duration
        /// Runs just after the child launches and before its process group is registered. Tests stall it to hold a
        /// launch in that window, where a busy machine can hold one.
        let afterLaunch: @Sendable (pid_t) -> Void

        /// 20 minutes: a direct-layout call with long reasoning has taken over 8 (Sonnet 5, 514 s). A call that runs
        /// this long is counted as the model's result (a `timeout` failure) and is not retried.
        public static let defaultTimeout: Duration = .seconds(1200)

        public init(timeout: Duration = SystemSubprocess.defaultTimeout) {
            self.init(timeout: timeout, shell: URL(filePath: "/bin/zsh"))
        }

        init(
            timeout: Duration = SystemSubprocess.defaultTimeout,
            shell: URL,
            pipeGrace: Duration = .seconds(3),
            afterLaunch: @escaping @Sendable (pid_t) -> Void = { _ in }
        ) {
            self.timeout = timeout
            self.shell = shell
            self.pipeGrace = pipeGrace
            self.afterLaunch = afterLaunch
        }

        /// The `-c` script. It first unsets every variable the CLI-backed models keep out of the child's environment,
        /// because the login shell's startup files run after the environment is set and could export them again. Then
        /// `exec "$0" "$@"` runs the tool with its arguments passed through untouched by the shell.
        static let script: String = {
            let names = ClaudeCodeLanguageModel.removedVariables + CodexLanguageModel.removedVariables
            let unsets =
                names.map { "unset \($0)" }
                + ClaudeCodeLanguageModel.removedVariablePrefixes.map { "unset -m '\($0)*'" }
            return (unsets + [#"exec "$0" "$@""#]).joined(separator: "; ")
        }()

        public func run(
            executable: String,
            arguments: [String],
            stdin: Data,
            workingDirectory: URL?,
            environment: [String: String]
        ) async throws -> SubprocessOutput {
            let process = Process()
            process.executableURL = shell
            process.arguments = ["--login", "-c", Self.script, executable] + arguments
            process.currentDirectoryURL = workingDirectory
            process.environment = environment
            let call = RunningProcess(
                process: process, stdin: stdin, timeout: timeout, pipeGrace: pipeGrace, afterLaunch: afterLaunch)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    call.start(continuation)
                }
            } onCancel: {
                call.stop(.cancelled)
            }
        }
    }

    /// One child process and everything collected from it.
    ///
    /// `Process` and `Pipe` are not `Sendable`. Every mutable field lives in `state` behind a mutex; the process and
    /// pipes are configured once in `start` before the child launches and afterwards only signaled or read here.
    private final class RunningProcess: @unchecked Sendable {
        enum StopReason {
            case cancelled
            case timedOut
        }

        struct State {
            var continuation: CheckedContinuation<SubprocessOutput, any Error>?
            var stdout = Data()
            var stderr = Data()
            var stdoutClosed = false
            var stderrClosed = false
            var status: Int32?
            var launched = false
            var finished = false
            var stopReason: StopReason?
        }

        private let process: Process
        private let stdin: Data
        private let timeout: Duration
        private let pipeGrace: Duration
        private let afterLaunch: @Sendable (pid_t) -> Void
        private let input = Pipe()
        private let output = Pipe()
        private let errors = Pipe()
        private let state = Mutex(State())

        init(
            process: Process, stdin: Data, timeout: Duration, pipeGrace: Duration,
            afterLaunch: @escaping @Sendable (pid_t) -> Void
        ) {
            self.process = process
            self.stdin = stdin
            self.timeout = timeout
            self.pipeGrace = pipeGrace
            self.afterLaunch = afterLaunch
        }

        func start(_ continuation: CheckedContinuation<SubprocessOutput, any Error>) {
            // Counted before the check for an early stop, so `ProcessGroups.terminateAll` either waits for this launch
            // to register its group or runs after the call was stopped, when nothing will launch.
            ProcessGroups.beginLaunch()
            let cancelledEarly = state.withLock { state in
                state.continuation = continuation
                return state.stopReason != nil
            }
            // Canceled before anything launched: nothing to terminate.
            guard !cancelledEarly else {
                ProcessGroups.endLaunch()
                return finish()
            }

            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            output.fileHandleForReading.readabilityHandler = { [self] handle in
                let data = handle.availableData
                state.withLock { state in
                    if data.isEmpty { state.stdoutClosed = true } else { state.stdout.append(data) }
                }
                if data.isEmpty { handle.readabilityHandler = nil }
                finish()
            }
            errors.fileHandleForReading.readabilityHandler = { [self] handle in
                let data = handle.availableData
                state.withLock { state in
                    if data.isEmpty { state.stderrClosed = true } else { state.stderr.append(data) }
                }
                if data.isEmpty { handle.readabilityHandler = nil }
                finish()
            }
            process.terminationHandler = { [self] process in
                let status = process.terminationStatus
                let pid = process.processIdentifier
                state.withLock { $0.status = status }
                finish()
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds(pipeGrace)) { [self] in
                    endAfterExit(pid: pid)
                }
            }
            do {
                try process.run()
            } catch {
                ProcessGroups.endLaunch()
                return fail(CLIModelError.launch(String(describing: error)))
            }
            let pid = process.processIdentifier
            afterLaunch(pid)
            ProcessGroups.endLaunch(tracking: pid)
            let stoppedWhileLaunching = state.withLock { state in
                state.launched = true
                return state.stopReason != nil
            }
            if stoppedWhileLaunching { terminate() }

            DispatchQueue.global().asyncAfter(deadline: .now() + seconds(timeout)) { [weak self] in
                self?.stop(.timedOut)
            }
            DispatchQueue.global().async { [input, stdin] in
                // A child that exits without reading its input must not kill this process with SIGPIPE.
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? input.fileHandleForWriting.write(contentsOf: stdin)
                try? input.fileHandleForWriting.close()
            }
        }

        /// Stops the call for `reason` and terminates the child, unless the call already finished or was stopped, or,
        /// for a timeout, the child has already exited on its own.
        func stop(_ reason: StopReason) {
            let launched = state.withLock { state -> Bool? in
                guard !state.finished, state.stopReason == nil else { return nil }
                if reason == .timedOut && state.status != nil { return nil }
                state.stopReason = reason
                return state.launched
            }
            guard let launched else { return }
            if launched { terminate() }
            finish()
        }

        /// Ends a call whose child exited `pipeGrace` ago but whose output pipes a helper still holds: takes what was
        /// read as the whole output and terminates what is left of the child's process group.
        private func endAfterExit(pid: pid_t) {
            let pending = state.withLock { state in
                guard !state.finished, state.stopReason == nil else { return false }
                state.stdoutClosed = true
                state.stderrClosed = true
                return true
            }
            guard pending else { return }
            if ProcessGroups.exists(pid) { signalGroup(of: pid, SIGTERM) }
            finish()
        }

        private func seconds(_ duration: Duration) -> Double {
            Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        }

        /// Sends SIGTERM to the child's process group, so the helpers a CLI starts end with it, and SIGKILL five seconds
        /// later to whatever of the group is left.
        private func terminate() {
            let pid = process.processIdentifier
            // The leader may have exited while a helper in its group still runs.
            guard process.isRunning || ProcessGroups.exists(pid) else { return }
            signalGroup(of: pid, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [process] in
                // The group outlives its leader while a helper is still in it.
                if process.isRunning || ProcessGroups.exists(pid) { signalGroup(of: pid, SIGKILL) }
            }
        }

        /// Resumes the caller when the call is complete: the child exited and both output pipes closed, or the call
        /// was stopped and the child exited (or never launched).
        private func finish() {
            let result = state.withLock {
                state -> (CheckedContinuation<SubprocessOutput, any Error>, Result<SubprocessOutput, any Error>)? in
                guard !state.finished, let continuation = state.continuation else { return nil }
                let outcome: Result<SubprocessOutput, any Error>
                if let reason = state.stopReason {
                    guard state.status != nil || !state.launched else { return nil }
                    outcome = .failure(reason == .cancelled ? CancellationError() : CLIModelError.timedOut(timeout))
                } else {
                    guard let status = state.status, state.stdoutClosed, state.stderrClosed else { return nil }
                    outcome = .success(SubprocessOutput(stdout: state.stdout, stderr: state.stderr, status: status))
                }
                state.finished = true
                state.continuation = nil
                return (continuation, outcome)
            }
            guard let (continuation, outcome) = result else { return }
            clearHandlers()
            continuation.resume(with: outcome)
        }

        private func fail(_ error: any Error) {
            let continuation = state.withLock { state in
                state.finished = true
                defer { state.continuation = nil }
                return state.continuation
            }
            clearHandlers()
            releaseAfterFailedLaunch()
            continuation?.resume(throwing: error)
        }

        private func clearHandlers() {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
        }

        /// Releases everything a launch that failed set up. The termination handler retains `self` and never fires
        /// when the child did not launch, so it is cleared here, and the pipes, which no child holds, are closed.
        private func releaseAfterFailedLaunch() {
            process.terminationHandler = nil
            for handle in [
                input.fileHandleForReading, input.fileHandleForWriting, output.fileHandleForReading,
                output.fileHandleForWriting, errors.fileHandleForReading, errors.fileHandleForWriting,
            ] {
                try? handle.close()
            }
        }
    }

    /// Sends `signal` to the process group `pid` leads, or to `pid` alone when it leads none.
    private func signalGroup(of pid: pid_t, _ signal: Int32) {
        if kill(-pid, signal) != 0 { kill(pid, signal) }
    }

    /// The process groups `SystemSubprocess` started, each led by one CLI. A group stays tracked until no process in
    /// it is left, not only until its leader exits, so a helper that outlives its CLI is still reached. A call counts
    /// as launching from the moment it starts until its group is tracked, or until it has stopped without launching,
    /// so that `terminateAll` does not miss a group whose CLI is already running but not yet tracked.
    public enum ProcessGroups {
        private struct State {
            var groups = Set<pid_t>()
            var launching = 0
        }

        private static let state = Mutex(State())

        /// A call is about to launch its CLI, unless it finds it was stopped first.
        static func beginLaunch() {
            state.withLock { $0.launching += 1 }
        }

        /// A call counted by `beginLaunch` is done launching: it tracks `pgid`, or launched nothing when it is nil.
        static func endLaunch(tracking pgid: pid_t? = nil) {
            state.withLock { state in
                if let pgid {
                    state.groups = state.groups.filter(exists)
                    state.groups.insert(pgid)
                }
                state.launching -= 1
            }
        }

        /// Whether any process is left in group `pgid`.
        static func exists(_ pgid: pid_t) -> Bool {
            kill(-pgid, 0) == 0
        }

        /// The tracked groups that still hold a process.
        public static var alive: [pid_t] {
            state.withLock { state in
                state.groups = state.groups.filter(exists)
                return Array(state.groups)
            }
        }

        private static var launching: Bool {
            state.withLock { $0.launching > 0 }
        }

        /// Sends SIGKILL to every tracked group at once, without waiting: for a process about to exit, as on a second
        /// Ctrl-C.
        public static func killAll() {
            for pgid in alive { signalGroup(of: pgid, SIGKILL) }
        }

        /// Ends every tracked group and returns once none is left: up to `grace` for the calls still launching to
        /// track their groups, then SIGTERM to each group, up to `grace` for them to exit, then SIGKILL to what
        /// remains, and a wait of up to a second more to confirm. Runs on a dispatch queue, and finishes even when the
        /// calling task is canceled.
        ///
        /// A canceled call returns as soon as it is stopped, and a `LanguageModelSession` whose task is canceled
        /// returns without waiting for its model's call, so a run can end while a call is between launching its CLI
        /// and tracking the CLI's group. That call has already been stopped and terminates the group itself once it is
        /// tracked, but nothing would wait for it.
        public static func terminateAll(grace: Duration = .seconds(5)) async {
            guard launching || !alive.isEmpty else { return }
            let seconds = Double(grace.components.seconds) + Double(grace.components.attoseconds) / 1e18
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async {
                    let deadline = Date().addingTimeInterval(seconds)
                    while launching && Date() < deadline {
                        usleep(20_000)
                    }
                    let groups = alive
                    for pgid in groups { signalGroup(of: pgid, SIGTERM) }
                    waitUntilGone(groups, seconds: seconds)
                    for pgid in groups where exists(pgid) { signalGroup(of: pgid, SIGKILL) }
                    waitUntilGone(groups, seconds: 1)
                    _ = alive
                    continuation.resume()
                }
            }
        }

        /// Waits up to `seconds` until each of `groups` holds no running process and its leader has been reaped. A
        /// process that has died but is not yet reaped is a zombie: `kill(-pgid, 0)` fails with EPERM for a group of
        /// zombies, as it does for an empty one, while `kill(pid, 0)` still succeeds. `Process` reaps each leader, a
        /// child of this process, on a dispatch queue, which a busy machine can delay, so the leader's own process ID is
        /// watched too. A helper whose leader has died is reaped by launchd, which this process cannot wait for.
        static func waitUntilGone(_ groups: [pid_t], seconds: Double) {
            let deadline = Date().addingTimeInterval(seconds)
            while groups.contains(where: { exists($0) || kill($0, 0) == 0 }) && Date() < deadline {
                usleep(20_000)
            }
        }
    }

    /// Where a CLI is found: `ATELIER_<NAME>_PATH` when set, else `preferred` when it is executable, else the bare
    /// name for the login shell to find.
    func resolveExecutable(_ name: String, preferred: String? = nil, environment: [String: String]) -> String {
        if let override = environment["ATELIER_\(name.uppercased())_PATH"], !override.isEmpty { return override }
        if let preferred, FileManager.default.isExecutableFile(atPath: preferred) { return preferred }
        return name
    }

    /// The output of a finished CLI call to parse, or the error the call failed with.
    ///
    /// A CLI reports most failures in its output and then exits non-zero (the installed `claude` exits 1 on every error
    /// result), so when stdout holds one of the `terminalEvents` the output is returned for the parser to classify,
    /// whatever the exit status. Otherwise a non-zero exit fails the call:
    /// - 126 or 127 with no JSON events at all is the shell saying it could not run or find the command, a launch
    ///   failure that never reached the model;
    /// - no JSON events at all and a usage error on stderr (`rejectedArgumentPhrases`) is a CLI that refused its
    ///   command line, such as one too old to know a flag: a setup failure that never reached the model;
    /// - a usage-limit message on stderr, for a CLI that passes its `limitPhrases`, is a `limit` failure;
    /// - output that `CLIModelError.classify` reads as `setup`, such as a login or unknown-model message, is setup;
    /// - anything else is a transport failure.
    func checkedOutput(
        _ output: SubprocessOutput,
        terminalEvents: Set<String> = [],
        limitPhrases: [String] = []
    ) throws -> Data {
        let events = jsonEvents(in: output.stdout)
        if events.contains(where: { terminalEvents.contains($0["type"] as? String ?? "") }) { return output.stdout }
        guard output.status == 0 else {
            let stderr = String(decoding: output.stderr, as: UTF8.self)
            let detail = stderr + String(decoding: output.stdout.suffix(1500), as: UTF8.self)
            if (output.status == 126 || output.status == 127) && events.isEmpty { throw CLIModelError.launch(detail) }
            if events.isEmpty && rejectedArgumentPhrases.contains(where: stderr.contains) {
                throw CLIModelError.rejectedArguments(detail)
            }
            if CLIModelError.mentions(stderr, limitPhrases) {
                throw CLIModelError.reported(kind: .limit, subtype: nil, message: stderr)
            }
            // Only stderr is read for setup wording: stdout can hold the model's own text.
            if CLIModelError.classify(subtype: nil, message: stderr) == .setup {
                throw CLIModelError.reported(kind: .setup, subtype: nil, message: detail)
            }
            throw CLIModelError.failed(status: output.status, stderr: detail)
        }
        return output.stdout
    }

    /// How the CLIs start a usage error for an unknown flag: `claude` (commander) prints "error: unknown option '…'"
    /// and `codex` (clap) "error: unexpected argument '…' found". Read from the installed binaries' strings (`claude`
    /// 2.1.284, `codex` 0.153.4), not from a real failure.
    let rejectedArgumentPhrases = ["error: unknown option '", "error: unexpected argument '"]

    /// Each line of `output` that parses as a JSON object.
    func jsonEvents(in output: Data) -> [[String: Any]] {
        output.split(separator: 0x0A).compactMap { line in
            try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
        }
    }
#endif
