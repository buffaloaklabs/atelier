#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioModels

    /// `StudioDesigner` against a stand-in `claude`, a shell script that makes no model call: stopping a call ends its
    /// CLI and keeps the call counted, and a stop before the launch releases it (decision 374). The ledger is a
    /// temporary one, never the owner's.
    @Suite(.serialized) final class StudioDesignerStandInTests {
        /// Starts a helper, records both process IDs as one line, and waits.
        private static let script = #"""
            #!/bin/sh
            /bin/sleep 90 &
            echo "$$ $!" >> "$ATELIER_STAND_IN_DIR/pids"
            cat > /dev/null
            wait
            """#

        private let directory: URL
        private let environment: [String: String]
        private var ledgerURL: URL { directory.appending(path: "data/evals/ledger.json") }

        init() throws {
            directory = FileManager.default.temporaryDirectory.appending(path: "atelier-studio-standin-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let script = directory.appending(path: "claude")
            try Data(Self.script.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            // No real CLI can be found: the login shell gets an empty home and a bare PATH.
            environment = [
                "ATELIER_CLAUDE_PATH": script.path, "ATELIER_STAND_IN_DIR": directory.path,
                "HOME": directory.path, "PATH": "/usr/bin:/bin",
                "ATELIER_DATA_DIR": directory.appending(path: "data").path,
            ]
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func designer(accounting: CallAccounting? = nil) -> StudioDesigner {
            let environment = environment
            let budget = StudioCallBudget(
                ledgerURL: ledgerURL, launchCap: 100,
                descriptor: { name in
                    ModelDescriptor(name: name, billing: .subscription, concurrency: 3) {
                        ClaudeCodeLanguageModel(model: "stand-in", runner: SystemSubprocess(), environment: environment)
                    }
                },
                modelNames: ["stand-in"], accounting: accounting)
            return StudioDesigner(
                budget: budget, solverOptions: StudioDesignerTests.solverOptions, planImages: nil,
                solveGate: SolveGate())
        }

        private func call() throws -> DesignCall {
            let room = try FixtureCatalog(root: repoRoot.appending(path: "Fixtures")).room("living-rect").validated()
            return DesignCall(
                room: room,
                brief: DesignBrief(
                    text: "Movies.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
                modelName: "stand-in", path: .direct, attachPlanImage: false, playbook: nil)
        }

        private func pids() -> [pid_t] {
            let text = (try? String(contentsOf: directory.appending(path: "pids"), encoding: .utf8)) ?? ""
            return text.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        }

        /// The processes of `pids` still running, or dead but unreaped by this process, their parent.
        private func alive(_ pids: [pid_t]) -> [pid_t] {
            pids.filter { pid in
                var info = kinfo_proc()
                var size = MemoryLayout<kinfo_proc>.stride
                var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
                guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
                let zombie = Int32(info.kp_proc.p_stat) == SZOMB
                return !zombie || info.kp_eproc.e_ppid == getpid()
            }
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        @Test func cancelingEndsTheCLIAndKeepsTheCallCounted() async throws {
            let designer = designer()
            let call = try call()
            let task = Task { await designer.design(call) { _ in } }
            for _ in 0..<2000 where pids().count < 2 { try await Task.sleep(for: .milliseconds(10)) }
            let started = pids()
            #expect(started.count == 2)
            task.cancel()
            let result = await task.value
            #expect(result.failure?.kind == .canceled)
            #expect(result.counted)
            #expect(alive(started).isEmpty)
            #expect(try await entries().map(\.outcome) == [.failed])
        }

        @Test func aStopBeforeTheLaunchIsReleased() async throws {
            let ledger = BudgetLedger(url: ledgerURL, cap: nil)
            let canceling = CallAccounting { model, billing in
                let settle = try await CallAccounting.counted(in: ledger).begin(model, billing)
                withUnsafeCurrentTask { $0?.cancel() }
                return settle
            }
            let designer = designer(accounting: canceling)
            let call = try call()
            let result = await Task { await designer.design(call) { _ in } }.value
            #expect(result.failure?.kind == .canceled)
            #expect(!result.counted)
            #expect(pids().isEmpty)
            #expect(try await entries().isEmpty)
        }
    }
#endif
