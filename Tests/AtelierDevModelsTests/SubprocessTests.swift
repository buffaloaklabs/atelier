#if os(macOS)
    import Foundation
    import Testing

    @testable import AtelierDevModels

    struct SubprocessTests {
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
