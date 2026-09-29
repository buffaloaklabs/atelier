#if os(macOS)
    import Foundation
    import Testing

    @testable import AtelierDevModels

    @Suite(.serialized) struct SubprocessTests {
        @Test func defaultTimeoutOutlastsALongReasoningCall() {
            // Sonnet 5 took 514 s on a direct-layout call in the smoke run; a call that runs to the limit is counted as
            // the model's result and not retried.
            #expect(SystemSubprocess.defaultTimeout == .seconds(1200))
            #expect(SystemSubprocess().timeout == SystemSubprocess.defaultTimeout)
        }

        @Test func systemSubprocessPassesArgumentsUntouchedThroughTheLoginShell() async throws {
            let output = try await SystemSubprocess().run(
                executable: "/usr/bin/printf", arguments: ["%s|", "a b", "", "$HOME", "*"], stdin: Data(),
                workingDirectory: FileManager.default.temporaryDirectory,
                environment: ProcessInfo.processInfo.environment)
            #expect(output.status == 0)
            #expect(String(decoding: output.stdout, as: UTF8.self) == "a b||$HOME|*|")
        }

        @Test func systemSubprocessFeedsStdinAndReportsTheExitStatus() async throws {
            let echoed = try await SystemSubprocess().run(
                executable: "/bin/cat", arguments: [], stdin: Data("hello".utf8), workingDirectory: nil,
                environment: ProcessInfo.processInfo.environment)
            #expect(echoed.stdout == Data("hello".utf8))

            let failed = try await SystemSubprocess().run(
                executable: "/usr/bin/false", arguments: [], stdin: Data(), workingDirectory: nil,
                environment: ProcessInfo.processInfo.environment)
            #expect(failed.status != 0)
            #expect(throws: CLIModelError.self) { try checkedOutput(failed) }
        }

        private func shell(
            _ script: String,
            runner: SystemSubprocess = SystemSubprocess(),
            workingDirectory: URL? = nil
        ) async throws -> SubprocessOutput {
            try await runner.run(
                executable: "/bin/sh", arguments: ["-c", script], stdin: Data(), workingDirectory: workingDirectory,
                environment: ProcessInfo.processInfo.environment)
        }

        @Test func systemSubprocessDrainsLargeStdoutAndStderr() async throws {
            let megabyte = 1_048_576
            let output = try await shell(
                "head -c \(megabyte) /dev/zero | tr '\\0' e >&2; head -c \(megabyte) /dev/zero | tr '\\0' o")
            #expect(output.status == 0)
            #expect(output.stderr.count == megabyte)
            #expect(output.stdout.count == megabyte)
            #expect(output.stdout.allSatisfy { $0 == UInt8(ascii: "o") })
        }

        @Test func systemSubprocessRunsCallsConcurrently() async throws {
            // More calls than the cooperative pool has threads, so a call that blocks a pool thread shows up here.
            let calls = max(8, 2 * ProcessInfo.processInfo.activeProcessorCount)
            let clock = ContinuousClock()
            let elapsed = try await clock.measure {
                try await withThrowingTaskGroup(of: Int32.self) { group in
                    for _ in 0..<calls {
                        group.addTask { try await self.shell("sleep 1").status }
                    }
                    for try await status in group {
                        #expect(status == 0)
                    }
                }
            }
            #expect(elapsed < .seconds(4))
        }

        @Test func systemSubprocessTerminatesTheChildWhenCancelled() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-cancel-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let pidFile = directory.appending(path: "pid")

            let task = Task { try await self.shell("echo $$ > pid; exec sleep 30", workingDirectory: directory) }
            var pid: pid_t?
            for _ in 0..<100 where pid == nil {
                try await Task.sleep(for: .milliseconds(50))
                let text = (try? String(contentsOf: pidFile, encoding: .utf8)) ?? ""
                pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let child = try #require(pid)
            let clock = ContinuousClock()
            let start = clock.now
            task.cancel()
            await #expect(throws: CancellationError.self) { _ = try await task.value }
            #expect(clock.now - start < .seconds(5))
            #expect(kill(child, 0) == -1)
        }

        /// Waits up to five seconds for every process in `pids` to be gone.
        private func allExit(_ pids: [pid_t]) async throws -> Bool {
            for _ in 0..<100 {
                if pids.allSatisfy({ kill($0, 0) == -1 }) { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }

        @Test func cancelingTerminatesTheChildsWholeProcessGroup() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-group-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let pidFile = directory.appending(path: "pids")

            // A CLI that starts a helper of its own, as `claude` and `codex` do, and waits for it.
            let task = Task {
                try await self.shell(
                    "sleep 30 & echo $$ $! > pids.tmp; mv pids.tmp pids; wait", workingDirectory: directory)
            }
            var pids: [pid_t] = []
            for _ in 0..<100 where pids.isEmpty {
                try await Task.sleep(for: .milliseconds(50))
                let text = (try? String(contentsOf: pidFile, encoding: .utf8)) ?? ""
                pids = text.split(separator: " ").compactMap {
                    pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            #expect(pids.count == 2)
            let child = try #require(pids.first)
            // The child leads its own process group, so the terminal's Ctrl-C does not reach it; the harness must.
            #expect(getpgid(child) == child)
            task.cancel()
            await #expect(throws: CancellationError.self) { _ = try await task.value }
            #expect(try await allExit(pids), "\(pids)")
        }

        @Test func aProcessGroupThatIgnoresSIGTERMGetsSIGKILL() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-kill-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let pidFile = directory.appending(path: "pids")
            let task = Task {
                try await self.shell(
                    "trap '' TERM; sleep 30 & echo $$ $! > pids.tmp; mv pids.tmp pids; wait",
                    workingDirectory: directory)
            }
            var pids: [pid_t] = []
            for _ in 0..<100 where pids.isEmpty {
                try await Task.sleep(for: .milliseconds(50))
                let text = (try? String(contentsOf: pidFile, encoding: .utf8)) ?? ""
                pids = text.split(separator: " ").compactMap {
                    pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            #expect(pids.count == 2)
            task.cancel()
            await #expect(throws: CancellationError.self) { _ = try await task.value }
            // SIGKILL follows five seconds after SIGTERM.
            for _ in 0..<40 where !pids.allSatisfy({ kill($0, 0) == -1 }) {
                try await Task.sleep(for: .milliseconds(250))
            }
            #expect(pids.allSatisfy { kill($0, 0) == -1 }, "\(pids)")
        }

        /// The number of file descriptors this process has open.
        private func openDescriptorCount() throws -> Int {
            try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        }

        @Test func failedLaunchesReleaseTheirPipes() async throws {
            let runner = SystemSubprocess(shell: URL(filePath: "/nonexistent/atelier-shell"))
            // Warm up, so descriptors Foundation opens once for its own use are not counted as a leak.
            _ = try? await runner.run(
                executable: "/usr/bin/true", arguments: [], stdin: Data(), workingDirectory: nil, environment: [:])
            let before = try openDescriptorCount()
            for _ in 0..<50 {
                await #expect(throws: CLIModelError.self) {
                    _ = try await runner.run(
                        executable: "/usr/bin/true", arguments: [], stdin: Data(), workingDirectory: nil,
                        environment: [:])
                }
            }
            // A leak costs six descriptors a launch (300 here) and never goes away. The suite runs serialized, but tests
            // in other suites may hold descriptors for a moment, so wait up to five seconds for the count to settle.
            var growth = try openDescriptorCount() - before
            for _ in 0..<100 where growth > 3 {
                try await Task.sleep(for: .milliseconds(50))
                growth = try openDescriptorCount() - before
            }
            #expect(growth <= 3)
        }

        @Test func scriptUnsetsEveryRemovedVariableBeforeExec() throws {
            let script = SystemSubprocess.script
            let exec = try #require(script.range(of: "exec "))
            for name in ClaudeCodeLanguageModel.removedVariables + CodexLanguageModel.removedVariables {
                let unset = try #require(script.range(of: "unset \(name)"), "\(name)")
                #expect(unset.upperBound <= exec.lowerBound, "\(name)")
            }
            for prefix in ClaudeCodeLanguageModel.removedVariablePrefixes {
                let unset = try #require(script.range(of: "unset -m '\(prefix)*'"), "\(prefix)")
                #expect(unset.upperBound <= exec.lowerBound, "\(prefix)")
            }
        }

        @Test func loginShellChildDoesNotSeeAPIKeys() async throws {
            var environment = ProcessInfo.processInfo.environment
            environment["ANTHROPIC_API_KEY"] = "sk-ant-test"
            environment["OPENAI_API_KEY"] = "sk-openai-test"
            environment["CLAUDE_CODE_ENTRYPOINT"] = "cli"
            environment["ATELIER_TEST_MARKER"] = "kept"
            let output = try await SystemSubprocess().run(
                executable: "/usr/bin/env", arguments: [], stdin: Data(), workingDirectory: nil,
                environment: environment)
            let names = String(decoding: output.stdout, as: UTF8.self).split(separator: "\n")
                .map { $0.split(separator: "=", maxSplits: 1).first.map(String.init) ?? "" }
            #expect(output.status == 0)
            #expect(names.contains("ATELIER_TEST_MARKER"))
            #expect(!names.contains("ANTHROPIC_API_KEY"))
            #expect(!names.contains("OPENAI_API_KEY"))
            #expect(!names.contains("CLAUDE_CODE_ENTRYPOINT"))
        }

        @Test func aFinishedAnswerIsReturnedWhenAHelperKeepsThePipesOpen() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-grace-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            // The CLI answers and exits, but a helper it started still holds its output pipes.
            let runner = SystemSubprocess(
                timeout: .seconds(8), shell: URL(filePath: "/bin/zsh"), pipeGrace: .milliseconds(300))
            let clock = ContinuousClock()
            let start = clock.now
            let output = try await shell(
                "sleep 30 & echo $! > helper; echo answer; exit 0", runner: runner, workingDirectory: directory)
            #expect(clock.now - start < .seconds(5))
            #expect(output.status == 0)
            #expect(String(decoding: output.stdout, as: UTF8.self) == "answer\n")
            // The helper is terminated with the rest of the finished call's process group.
            let helper = try #require(
                pid_t(
                    try String(contentsOf: directory.appending(path: "helper"), encoding: .utf8)
                        .trimmingCharacters(in: .whitespacesAndNewlines)))
            #expect(try await allExit([helper]))
        }

        /// The first line of `file` as a process ID, once it exists.
        private func pid(in file: URL) async throws -> pid_t? {
            for _ in 0..<100 {
                let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                if let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return pid }
                try await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }

        @Test func aGroupStaysTrackedUntilItsLastProcessIsGoneAndKillAllReachesIt() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-track-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            // The CLI exits at once; its helper ignores SIGTERM and holds no pipe.
            let output = try await shell(
                "( trap '' TERM; exec sleep 30 ) > /dev/null 2>&1 & echo $! > helper; echo $$ > leader; exit 0",
                workingDirectory: directory)
            #expect(output.status == 0)
            let helper = try #require(try await pid(in: directory.appending(path: "helper")))
            let leader = try #require(try await pid(in: directory.appending(path: "leader")))
            #expect(kill(leader, 0) == -1)
            #expect(ProcessGroups.alive.contains(leader))
            ProcessGroups.killAll()
            #expect(try await allExit([helper]))
            #expect(!ProcessGroups.alive.contains(leader))
        }

        /// A leader that has died but that its parent, this process, has not yet reaped is a zombie: `kill(-pgid, 0)`
        /// then fails as for an empty group, while the leader still takes up its process ID. `Process` reaps its child
        /// on a dispatch queue, which a busy machine can delay; here the test is the parent and reaps a second late.
        @Test func waitingForAGroupWaitsUntilItsLeaderIsReaped() throws {
            var attributes: posix_spawnattr_t?
            posix_spawnattr_init(&attributes)
            defer { posix_spawnattr_destroy(&attributes) }
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
            posix_spawnattr_setpgroup(&attributes, 0)
            let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
            defer { for argument in arguments { free(argument) } }
            var leader: pid_t = 0
            try #require(posix_spawn(&leader, "/bin/sleep", nil, &attributes, arguments, environ) == 0)
            let reaped = DispatchSemaphore(value: 0)
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [leader] in
                var status: Int32 = 0
                waitpid(leader, &status, 0)
                reaped.signal()
            }
            kill(leader, SIGKILL)
            ProcessGroups.waitUntilGone([leader], seconds: 5)
            #expect(kill(leader, 0) == -1, "the group's leader \(leader) is not yet reaped")
            reaped.wait()
        }

        @Test func cancelingInsideTheGraceEndsAHelperThatHoldsThePipes() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-grace-cancel-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let runner = SystemSubprocess(
                timeout: .seconds(30), shell: URL(filePath: "/bin/zsh"), pipeGrace: .seconds(20))
            let task = Task {
                try await self.shell(
                    "sleep 30 & echo $! > helper.tmp; mv helper.tmp helper; exit 0", runner: runner,
                    workingDirectory: directory)
            }
            let helper = try #require(try await pid(in: directory.appending(path: "helper")))
            try await Task.sleep(for: .milliseconds(300))
            task.cancel()
            _ = try? await task.value
            #expect(try await allExit([helper]))
        }

        @Test func systemSubprocessTimesOut() async throws {
            let clock = ContinuousClock()
            let start = clock.now
            // `sleep` runs as a grandchild that keeps the output pipes open after the shell is terminated.
            await #expect {
                _ = try await self.shell("sleep 5; echo done", runner: SystemSubprocess(timeout: .milliseconds(500)))
            } throws: { error in
                guard case CLIModelError.timedOut = error else { return false }
                return true
            }
            #expect(clock.now - start < .seconds(4))
        }
    }
#endif
