#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import Foundation
    import Testing

    @testable import AtelierEvals

    /// Runs through a CLI-backed model whose CLI is a shell script the test writes, so the runner, the model and
    /// `SystemSubprocess` run for real without calling a model.
    @Suite(.serialized) struct StandInCLITests {
        /// Writes `body` as an executable `sh` script named `claude` in `directory` and returns its path.
        private func standIn(_ body: String, in directory: URL) throws -> URL {
            let url = directory.appending(path: "claude")
            try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }

        private func claude(_ script: URL, directory: URL, concurrency: Int) -> ModelDescriptor {
            var environment = ProcessInfo.processInfo.environment
            environment["ATELIER_CLAUDE_PATH"] = script.path
            environment["ATELIER_STAND_IN_DIR"] = directory.path
            let fixed = environment
            return ModelDescriptor(name: "claude-code:stand-in", billing: .subscription, concurrency: concurrency) {
                ClaudeCodeLanguageModel(model: "stand-in", environment: fixed)
            }
        }

        /// The process IDs the stand-in wrote, one line per call: the CLI's own and its helper's.
        private func calls(in directory: URL) -> [[pid_t]] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return names.filter { $0.hasPrefix("call-") }.sorted().compactMap { name in
                let text = try? String(contentsOf: directory.appending(path: name), encoding: .utf8)
                let pids = (text ?? "").split(separator: " ").compactMap {
                    pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                return pids.count == 2 ? pids : nil
            }
        }

        @Test func interruptingARunTerminatesTheCLIsInFlightAndEndsPromptly() async throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let calls = directory.appending(path: "calls")
            try FileManager.default.createDirectory(at: calls, withIntermediateDirectories: true)
            // A CLI that never answers: it starts a helper, records both process IDs, and waits.
            let script = try standIn(
                #"sleep 60 & echo $$ $! > "$ATELIER_STAND_IN_DIR/tmp-$$"; mv "$ATELIER_STAND_IN_DIR/tmp-$$" "$ATELIER_STAND_IN_DIR/call-$$"; wait"#,
                in: directory)
            let store = try EvalRunStore.newRun(in: directory, name: "interrupt")
            let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
            let runner = EvalRunner(
                cases: (1...4).map { livingRectCase("living-rect--\($0)") },
                models: [claude(script, directory: calls, concurrency: 2)], fixtures: fixtures, store: store,
                ledger: ledger, attachPlanImage: false)
            let run = Task { try await runner.run { _ in } }
            for _ in 0..<200 where self.calls(in: calls).count < 2 {
                try await Task.sleep(for: .milliseconds(50))
            }
            let started = self.calls(in: calls)
            #expect(started.count == 2)

            let clock = ContinuousClock()
            let interruptedAt = clock.now
            run.cancel()
            let status = try await run.value
            // Far below the stand-in's 60 s, but loose: the rest of the suite can keep the cooperative pool busy.
            #expect(clock.now - interruptedAt < .seconds(30))
            #expect(status == .cancelled)
            for _ in 0..<100 where !started.joined().allSatisfy({ kill($0, 0) == -1 }) {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(started.joined().allSatisfy { kill($0, 0) == -1 }, "\(started)")
            // No other call started, and the two interrupted calls are counted but leave no outcome, so a resume runs
            // all four cases as first attempts.
            #expect(self.calls(in: calls).count == 2)
            #expect(store.outcomes().isEmpty)
            #expect(try await ledger.subscriptionCallsUsed == 2)
            #expect(try await ledger.entries.allSatisfy { $0.outcome == .failed })
            #expect(try store.runInfo().status == .cancelled)
        }
    }
#endif
