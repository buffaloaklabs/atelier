#if os(macOS)
    import ArgumentParser
    import AtelierDesigner
    import AtelierEvals
    import Foundation
    import Testing

    @testable import AtelierCLIKit
    @testable import AtelierDevModels

    /// `eval run` through its own interruptible path against stand-in CLIs, shell scripts that make no model call: no
    /// process the run started may outlive it.
    extension StandInCLISuites {
        @Suite(.serialized) struct StandInInterruptTests {
            /// How the stand-in `claude` behaves.
            enum Mode: String, CaseIterable {
                /// It and its helper end on SIGTERM.
                case plain
                /// It ignores SIGTERM; its helper does not.
                case leaderIgnoresTerm
                /// Its helper ignores SIGTERM; it does not.
                case helperIgnoresTerm
                /// Its helper is in its group but is the child of a holder outside it that never reaps it, so once killed
                /// the helper stays a zombie that `atelier` cannot reap, as a helper launchd has not yet reaped does.
                case helperReapedLate
            }

            /// The stand-in: starts a helper, records both process IDs as one line, and waits. `ATELIER_STAND_IN_EXIT`
            /// set makes it print that file's lines and exit 1 instead of waiting, leaving its helper behind. In
            /// `helperReapedLate` the holder records the line, and its own process ID in `holders`.
            private static let script = #"""
                #!/bin/sh
                dir="$ATELIER_STAND_IN_DIR"
                case "$ATELIER_STAND_IN_MODE" in
                  leaderIgnoresTerm) trap '' TERM; /bin/sleep 90 & ;;
                  helperIgnoresTerm) ( trap '' TERM; exec /bin/sleep 90 ) & ;;
                  helperReapedLate) /usr/bin/perl -e '
                      setpgrp(0, 0);
                      my ($group, $dir) = @ARGV;
                      my $helper = fork;
                      if ($helper == 0) { setpgrp(0, $group); exec "/bin/sleep", "90"; }
                      setpgrp($helper, $group);
                      open(my $holders, ">>", "$dir/holders"); print $holders "$$\n"; close $holders;
                      open(my $pids, ">>", "$dir/pids"); print $pids "$group $helper\n"; close $pids;
                      sleep 60;' "$$" "$dir" < /dev/null > /dev/null 2>&1 & ;;
                  *) /bin/sleep 90 & ;;
                esac
                [ "$ATELIER_STAND_IN_MODE" = helperReapedLate ] || echo "$$ $!" >> "$dir/pids"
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
                        "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals")
                            .path,
                    ],
                    knownModels: [],
                    resolveModel: { name in
                        ModelDescriptor(name: name, billing: .subscription, concurrency: 3) {
                            ClaudeCodeLanguageModel(model: "stand-in", runner: runner, environment: fixed)
                        }
                    })
                return Setup(directory: directory, environment: environment)
            }

            /// Every process ID the stand-ins wrote to `file`.
            private func pids(in directory: URL, file: String = "pids") -> [pid_t] {
                let text = (try? String(contentsOf: directory.appending(path: file), encoding: .utf8)) ?? ""
                return text.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
            }

            /// Whether `pid` is a zombie, a process that has died but that its parent has not reaped, and its parent; nil
            /// once it is gone.
            private func status(of pid: pid_t) -> (zombie: Bool, parent: pid_t)? {
                var info = kinfo_proc()
                var size = MemoryLayout<kinfo_proc>.stride
                var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
                guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
                return (Int32(info.kp_proc.p_stat) == SZOMB, info.kp_eproc.e_ppid)
            }

            /// The processes of `pids` left behind: those still running, and those that have died but that this process,
            /// their parent, has not reaped. `kill(pid, 0)` succeeds for any zombie, but a helper whose CLI has died is
            /// reaped by launchd, or by whatever process started it, which `atelier` cannot do or wait for.
            private func alive(_ pids: [pid_t]) -> [pid_t] {
                pids.filter { pid in
                    guard let status = status(of: pid) else { return false }
                    return !status.zombie || status.parent == getpid()
                }
            }

            /// Each of `pids` as the kernel has it, for a failure message.
            private func describe(_ pids: [pid_t]) -> String {
                pids.map { pid in
                    guard let status = status(of: pid) else { return "\(pid) gone" }
                    return "\(pid) \(status.zombie ? "zombie" : "running"), parent \(status.parent)"
                }.joined(separator: "; ") + " (this process is \(getpid()))"
            }

            /// Each outcome the run stored, with its failure kind and message, for a failure message: what the stand-in did
            /// when it did not start as expected.
            private func outcomes(in directory: URL) -> String {
                let evals = directory.appending(path: "data/evals")
                let runs = (try? FileManager.default.contentsOfDirectory(atPath: evals.path))?.sorted() ?? []
                let lines = runs.flatMap { name in
                    EvalRunStore(root: evals.appending(path: name)).outcomes().map { outcome in
                        let failure =
                            outcome.record.failure.map { "\($0.kind.rawValue): \($0.message)" } ?? "no failure"
                        return "\(outcome.caseID) \(failure)"
                    }
                }
                return lines.isEmpty ? "no outcome stored" : lines.joined(separator: "; ")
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
                #expect(started.count == 4, "\(started); outcomes so far: \(outcomes(in: setup.directory))")
                kill(getpid(), SIGINT)
                await #expect(throws: ExitCode(130)) { try await run.value }
                if started.count != 4 {
                    Issue.record("\(mode): the run's outcomes once it returned: \(outcomes(in: setup.directory))")
                }
                // Checked the moment the command returns: nothing is left to finish on its own.
                #expect(alive(started).isEmpty, "\(mode): \(alive(started)) of \(started) alive: \(describe(started))")
                for pid in alive(started) + pids(in: setup.directory, file: "holders") { kill(pid, SIGKILL) }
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
                for _ in 0..<600 where pids(in: setup.directory).count < 4 {
                    try await Task.sleep(for: .milliseconds(50))
                }
                let started = pids(in: setup.directory)
                #expect(started.count == 4, "\(started)")
                kill(getpid(), SIGINT)
                await #expect(throws: ExitCode(130)) { try await run.value }
                // The launch held in its window finishes after the run returns and is then terminated; on a loaded
                // machine that takes a moment, so wait up to 10 s for it to go (decision 247).
                for _ in 0..<200 where !alive(started).isEmpty {
                    try await Task.sleep(for: .milliseconds(50))
                }
                #expect(alive(started).isEmpty, "\(alive(started)) of \(started) alive: \(describe(started))")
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
                #expect(alive(started).isEmpty, "\(alive(started)) of \(started) alive: \(describe(started))")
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
                #expect(alive(started).isEmpty, "\(alive(started)) of \(started) alive: \(describe(started))")
                for pid in alive(started) { kill(pid, SIGKILL) }
            }
        }
    }
#endif
