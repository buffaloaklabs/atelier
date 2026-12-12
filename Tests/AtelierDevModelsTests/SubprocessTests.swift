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
            // Run one after another, the calls would take `calls` seconds; half that leaves room for a loaded machine
            // while still failing when calls wait on each other (decision 247).
            #expect(elapsed < .seconds(calls / 2))
        }

        @Test func systemSubprocessTerminatesTheChildWhenCanceled() async throws {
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
            for name in ClaudeCodeLanguageModel.removedVariables + CodexLanguageModel.removedVariables
                + AntigravityLanguageModel.removedVariables
            {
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
            environment["GEMINI_API_KEY"] = "gemini-test"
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
            #expect(!names.contains("GEMINI_API_KEY"))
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
            try await ProcessGroups.withNewScope { try await groupStaysTrackedUntilItsLastProcessIsGone() }
        }

        private func groupStaysTrackedUntilItsLastProcessIsGone() async throws {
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

        /// A run interrupted while its calls' own SIGTERM has already killed every process of a group, but before
        /// `Process` has reaped the group's leader, as a busy machine delays: `terminateAll` must still wait for the
        /// leader, though no process of the group is running. Here the test is the leader's parent and reaps it a
        /// second late; the group is tracked as a call tracks its CLI's.
        @Test func terminatingAGroupWhoseProcessesHaveDiedWaitsForItsLeaderToBeReaped() async throws {
            try await ProcessGroups.withNewScope { try await terminatingDeadGroupWaitsForItsLeader() }
        }

        private func terminatingDeadGroupWaitsForItsLeader() async throws {
            let leader = try spawn(["/bin/sleep", "30"])
            ProcessGroups.beginLaunch()
            ProcessGroups.endLaunch(tracking: leader)
            kill(leader, SIGKILL)
            // Dead and unreaped: the group holds no running process, and the leader keeps its process ID.
            for _ in 0..<200 where isZombie(leader) == false {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(isZombie(leader) == true)
            #expect(!ProcessGroups.exists(leader))
            // The leader is already a zombie, so `waitpid` returns at once.
            let reaper = Task.detached { [leader] in
                try? await Task.sleep(for: .seconds(1))
                var status: Int32 = 0
                waitpid(leader, &status, 0)
            }
            await ProcessGroups.terminateAll(grace: .seconds(5))
            #expect(kill(leader, 0) == -1, "terminateAll returned before the group's leader \(leader) was reaped")
            await reaper.value
            #expect(!ProcessGroups.alive.contains(leader))
        }

        /// The kernel's state of `pid`: nil once it is gone, else whether it is a zombie.
        private func isZombie(_ pid: pid_t) -> Bool? {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            return Int32(info.kp_proc.p_stat) == SZOMB
        }

        /// Spawns `arguments` in process group `group`, or in a group of its own when it is 0.
        private func spawn(_ arguments: [String], group: pid_t = 0) throws -> pid_t {
            var attributes: posix_spawnattr_t?
            posix_spawnattr_init(&attributes)
            defer { posix_spawnattr_destroy(&attributes) }
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
            posix_spawnattr_setpgroup(&attributes, group)
            let pointers: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
            defer { for pointer in pointers { free(pointer) } }
            var pid: pid_t = 0
            try #require(posix_spawn(&pid, arguments[0], nil, &attributes, pointers, environ) == 0)
            return pid
        }

        /// A process killed with SIGKILL is skipped by `kill(-pgid, 0)` while it tears itself down, which takes longer
        /// the more memory it holds and the busier the machine is, though the kernel still lists it as running: a
        /// group must read as existing until each of its processes is a zombie. The helper holds 512 MB, so its exit
        /// takes milliseconds. `exists` is read before the helper's state, so a helper that turns into a zombie
        /// between the two reads is never taken for a miss.
        @Test func aGroupExistsUntilEachOfItsProcessesIsAZombie() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-exiting-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let ready = directory.appending(path: "ready")
            let leader = try spawn(["/bin/sleep", "30"])
            let helper = try spawn(
                [
                    "/usr/bin/perl", "-e",
                    #"my $hold = "a" x (512 * 1024 * 1024); open(my $f, ">", $ARGV[0]); close $f; sleep 60;"#,
                    ready.path,
                ], group: leader)
            for _ in 0..<1000 where !FileManager.default.fileExists(atPath: ready.path) {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(FileManager.default.fileExists(atPath: ready.path))
            var status: Int32 = 0
            kill(leader, SIGKILL)
            waitpid(leader, &status, 0)
            kill(helper, SIGKILL)
            var misses = 0
            var exiting = 0
            while true {
                let exists = ProcessGroups.exists(leader)
                guard let zombie = isZombie(helper) else { break }
                if zombie {
                    waitpid(helper, &status, 0)
                    continue
                }
                exiting += 1
                if !exists { misses += 1 }
            }
            #expect(misses == 0, "the group read as empty \(misses) times of \(exiting) while its helper was exiting")
        }

        /// A tracked leader's ID, once reaped, can be taken by an unrelated process of the same user that leads no
        /// group. `kill(pid, 0)` then succeeds, so the ID stays tracked, but neither `killAll` nor `terminateAll` may
        /// signal that process: they signal process groups only. The stand-in is spawned in this process's own group,
        /// so it leads none, and is tracked by its ID as a call tracks its CLI's.
        @Test func aTrackedIDOfAProcessLeadingNoGroupIsNotSignaled() async throws {
            try await ProcessGroups.withNewScope { try await trackedIDLeadingNoGroupIsNotSignaled() }
        }

        private func trackedIDLeadingNoGroupIsNotSignaled() async throws {
            var attributes: posix_spawnattr_t?
            posix_spawnattr_init(&attributes)
            defer { posix_spawnattr_destroy(&attributes) }
            let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
            defer { for argument in arguments { free(argument) } }
            var unrelated: pid_t = 0
            try #require(posix_spawn(&unrelated, "/bin/sleep", nil, &attributes, arguments, environ) == 0)
            defer {
                kill(unrelated, SIGKILL)
                var status: Int32 = 0
                waitpid(unrelated, &status, 0)
            }
            #expect(kill(-unrelated, 0) == -1 && errno == ESRCH)
            ProcessGroups.beginLaunch()
            ProcessGroups.endLaunch(tracking: unrelated)
            ProcessGroups.killAll()
            await ProcessGroups.terminateAll(grace: .milliseconds(300))
            #expect(isZombie(unrelated) == false, "the process leading no group was signaled")
        }

        /// `killAll` and `terminateAll` reach only the groups of the scope they are called in: the tests of one test
        /// process share `ProcessGroups`, and a test that ended every tracked group ended other tests' CLIs in flight.
        @Test func killingAndTerminatingInAScopeSparesACallMadeOutsideIt() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-scope-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let started = directory.appending(path: "started")
            let outside = Task {
                try await shell("touch started; sleep 3; echo finished", workingDirectory: directory)
            }
            // Canceling a call terminates its CLI's group, so neither call outlives a failed requirement.
            do {
                for _ in 0..<6000 where !FileManager.default.fileExists(atPath: started.path) {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(FileManager.default.fileExists(atPath: started.path))
            } catch {
                outside.cancel()
                _ = try? await outside.value
                throw error
            }
            try await ProcessGroups.withNewScope {
                let inside = Task { try await shell("sleep 30") }
                do {
                    for _ in 0..<6000 where ProcessGroups.alive.isEmpty {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    let tracked = ProcessGroups.alive
                    try #require(tracked.count == 1, "the scope tracks \(tracked), not its one call")
                } catch {
                    inside.cancel()
                    outside.cancel()
                    _ = try? await inside.value
                    _ = try? await outside.value
                    throw error
                }
                ProcessGroups.killAll()
                await ProcessGroups.terminateAll(grace: .milliseconds(300))
                let ended = try await inside.value
                #expect(ended.status != 0, "the call inside the scope was not ended")
            }
            let output = try await outside.value
            #expect(output.status == 0, "the call outside the scope ended with status \(output.status)")
            #expect(String(decoding: output.stdout, as: UTF8.self) == "finished\n")
        }

        /// `terminateEveryGroup` reaches the groups of every scope, not only the caller's (decision 376). It is
        /// exercised through `terminateGroups(in:grace:)` with this test's two scopes, so other tests' CLIs in this
        /// process are spared.
        @Test func terminateEveryGroupReachesEveryScope() async throws {
            var scopes: Set<ProcessGroups.Scope> = []
            var calls: [Task<SubprocessOutput, any Error>] = []
            for _ in 0..<2 {
                try await ProcessGroups.withNewScope {
                    scopes.insert(ProcessGroups.scope)
                    calls.append(Task { try await shell("sleep 30") })
                    for _ in 0..<6000 where ProcessGroups.alive.isEmpty {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    try #require(ProcessGroups.alive.count == 1)
                }
            }
            #expect(scopes.count == 2)
            await ProcessGroups.withNewScope {
                await ProcessGroups.terminateGroups(in: scopes, grace: .seconds(1))
            }
            for call in calls {
                let ended = try await call.value
                #expect(ended.status != 0, "a call in another scope was not ended")
            }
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
