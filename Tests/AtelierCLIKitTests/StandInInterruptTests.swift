#if os(macOS)
    import ArgumentParser
    import AtelierDesigner
    import Foundation
    import Testing

    @testable import AtelierCLIKit
    @testable import AtelierDevModels

    /// `eval run` through its own interruptible path against stand-in CLIs, shell scripts that make no model call: no
    /// process the run started may outlive it.
    @Suite(.serialized) struct StandInInterruptTests {
        /// How the stand-in `claude` behaves.
        enum Mode: String, CaseIterable {
            /// It and its helper end on SIGTERM.
            case plain
            /// It ignores SIGTERM; its helper does not.
            case leaderIgnoresTerm
            /// Its helper ignores SIGTERM; it does not.
            case helperIgnoresTerm
        }

        /// The stand-in: starts a helper, records both process IDs as one line, and waits. `ATELIER_STAND_IN_EXIT`
        /// set makes it print that file's lines and exit 1 instead of waiting, leaving its helper behind.
        private static let script = #"""
            #!/bin/sh
            dir="$ATELIER_STAND_IN_DIR"
            case "$ATELIER_STAND_IN_MODE" in
              leaderIgnoresTerm) trap '' TERM; /bin/sleep 90 & ;;
              helperIgnoresTerm) ( trap '' TERM; exec /bin/sleep 90 ) & ;;
              *) /bin/sleep 90 & ;;
            esac
            echo "$$ $!" >> "$dir/pids"
            cat > /dev/null
            if [ -n "$ATELIER_STAND_IN_EXIT" ]; then cat "$ATELIER_STAND_IN_EXIT"; exit 1; fi
            wait
            """#

        private struct Setup {
            var directory: URL
            var environment: CommandEnvironment
        }

        /// A data directory, the stand-in, and an environment whose one model runs it with `runner`.
        private func setup(
            _ mode: Mode,
            runner: SystemSubprocess = SystemSubprocess(),
            exitWith events: String? = nil
        ) throws -> Setup {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-standin-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let script = directory.appending(path: "claude")
            try Data(Self.script.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            // No real CLI can be found: the login shell gets an empty home and a bare PATH.
            var variables = [
                "ATELIER_CLAUDE_PATH": script.path, "ATELIER_STAND_IN_DIR": directory.path,
                "ATELIER_STAND_IN_MODE": mode.rawValue, "HOME": directory.path, "PATH": "/usr/bin:/bin",
            ]
            if let events {
                let file = directory.appending(path: "events")
                try Data(events.utf8).write(to: file)
                variables["ATELIER_STAND_IN_EXIT"] = file.path
            }
            let fixed = variables
            let environment = CommandEnvironment(
                variables: [
                    "ATELIER_DATA_DIR": directory.appending(path: "data").path,
                    "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                    "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
                ],
                knownModels: [],
                resolveModel: { name in
                    ModelDescriptor(name: name, billing: .subscription, concurrency: 3) {
                        ClaudeCodeLanguageModel(model: "stand-in", runner: runner, environment: fixed)
                    }
                })
            return Setup(directory: directory, environment: environment)
        }

        /// Every process ID the stand-ins wrote.
        private func pids(in directory: URL) -> [pid_t] {
            let text = (try? String(contentsOf: directory.appending(path: "pids"), encoding: .utf8)) ?? ""
            return text.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        }

        private func alive(_ pids: [pid_t]) -> [pid_t] {
            pids.filter { kill($0, 0) == 0 }
        }

        private func command() throws -> EvalCommand.Run {
            try EvalCommand.Run.parse([
                "--cases", "living-rect--*", "--models", "stand-in", "--no-image", "--cap", "10",
            ])
        }

        @Test(arguments: Mode.allCases)
        func anInterruptedRunLeavesNoProcessBehind(mode: Mode) async throws {
            let setup = try setup(mode)
            defer { try? FileManager.default.removeItem(at: setup.directory) }
            let command = try command()
            let run = Task {
                try await CommandEnvironment.$current.withValue(setup.environment) {
                    try await command.runInterruptibly(console: CapturedConsole().console, signalNumber: SIGINT)
                }
            }
            // Two cases, so two CLIs and two helpers.
            for _ in 0..<200 where pids(in: setup.directory).count < 4 {
                try await Task.sleep(for: .milliseconds(50))
            }
            let started = pids(in: setup.directory)
            #expect(started.count == 4, "\(started)")
            kill(getpid(), SIGINT)
            await #expect(throws: ExitCode(130)) { try await run.value }
            // Checked the moment the command returns: nothing is left to finish on its own.
            #expect(alive(started).isEmpty, "\(mode): \(alive(started)) of \(started) alive")
            for pid in alive(started) { kill(pid, SIGKILL) }
        }

        /// Ctrl-C while a call is between launching its CLI and registering the CLI's process group, a window a busy
        /// machine can hold open: the canceled call returns at once, and the model session does not wait for it, so the
        /// run ends while that launch is still in progress. The hook holds both launches in that window.
        @Test func anInterruptDuringALaunchLeavesNoProcessBehind() async throws {
            let runner = SystemSubprocess(shell: URL(filePath: "/bin/zsh"), afterLaunch: { _ in usleep(2_000_000) })
            let setup = try setup(.leaderIgnoresTerm, runner: runner)
            defer { try? FileManager.default.removeItem(at: setup.directory) }
            let command = try command()
            let run = Task {
                try await CommandEnvironment.$current.withValue(setup.environment) {
                    try await command.runInterruptibly(console: CapturedConsole().console, signalNumber: SIGINT)
                }
            }
            for _ in 0..<200 where pids(in: setup.directory).count < 4 {
                try await Task.sleep(for: .milliseconds(50))
            }
            let started = pids(in: setup.directory)
            #expect(started.count == 4, "\(started)")
            kill(getpid(), SIGINT)
            await #expect(throws: ExitCode(130)) { try await run.value }
            #expect(alive(started).isEmpty, "\(alive(started)) of \(started) alive")
            for pid in alive(started) { kill(pid, SIGKILL) }
        }

        @Test func aCallStoppedAtTheTimeLimitLeavesNoProcessBehind() async throws {
            let setup = try setup(.helperIgnoresTerm, runner: SystemSubprocess(timeout: .seconds(1)))
            defer { try? FileManager.default.removeItem(at: setup.directory) }
            let status = try await CommandEnvironment.$current.withValue(setup.environment) {
                try await command().runInterruptibly(console: CapturedConsole().console, signalNumber: SIGINT)
            }
            #expect(status == .completed)
            let started = pids(in: setup.directory)
            #expect(started.count == 4, "\(started)")
            #expect(alive(started).isEmpty, "\(alive(started)) of \(started) alive")
            for pid in alive(started) { kill(pid, SIGKILL) }
        }

        @Test func aUsageLimitLeavesNoProcessBehind() async throws {
            let limit = "Claude AI usage limit reached|1790000000"
            let events =
                #"{"type":"system","subtype":"init"}"# + "\n"
                + #"{"type":"result","subtype":"success","is_error":true,"result":"\#(limit)"}"# + "\n"
            let setup = try setup(.helperIgnoresTerm, exitWith: events)
            defer { try? FileManager.default.removeItem(at: setup.directory) }
            let status = try await CommandEnvironment.$current.withValue(setup.environment) {
                try await command().runInterruptibly(console: CapturedConsole().console, signalNumber: SIGINT)
            }
            #expect(status == .stoppedAtLimit)
            let started = pids(in: setup.directory)
            #expect(!started.isEmpty)
            #expect(alive(started).isEmpty, "\(alive(started)) of \(started) alive")
            for pid in alive(started) { kill(pid, SIGKILL) }
        }
    }
#endif
