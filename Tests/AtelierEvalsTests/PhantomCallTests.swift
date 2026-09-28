#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import Foundation
    import Testing

    @testable import AtelierEvals

    struct PhantomCallTests {
        @Test func missingCLIBinarySpendsNoBudget() async throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = try EvalRunStore.newRun(in: directory, name: "missing-cli")
            let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 20)
            // `claude` is never launched: the login shell is told to run a file that does not exist, and exits 127.
            let environment = [
                "ATELIER_CLAUDE_PATH": directory.appending(path: "no-such-claude").path, "HOME": directory.path,
                "PATH": "/usr/bin:/bin",
            ]
            let model = ModelDescriptor(name: "claude-code:claude-sonnet-5", billing: .subscription, concurrency: 3) {
                ClaudeCodeLanguageModel(model: "claude-sonnet-5", environment: environment)
            }
            let cases = (1...10).map { livingRectCase("living-rect--\($0)") }
            let runner = EvalRunner(
                cases: cases, models: [model], fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false)
            let status = try await runner.run { _ in }
            #expect(status == .completedWithErrors)
            #expect(try await ledger.subscriptionCallsUsed == 0)
            #expect(try await ledger.entries.isEmpty)
            let outcomes = store.outcomes()
            #expect(outcomes.count == 10)
            #expect(outcomes.allSatisfy { $0.setupFailed && $0.record.failure?.beforeModelCall == true })

            // A setup failure is not retried.
            _ = try await runner.run { _ in }
            #expect(store.outcomes().allSatisfy { $0.attempt == 1 })
        }
    }
#endif
