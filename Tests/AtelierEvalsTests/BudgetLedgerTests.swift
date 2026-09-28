import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct BudgetLedgerTests {
    @Test func ledgerSurvivesReload() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "evals/ledger.json")

        let first = BudgetLedger(url: url, cap: 3)
        for _ in 0..<2 {
            let reservation = try await first.reserve(model: "codex:gpt-6-astra", billing: .subscription)
            await first.settle(reservation, succeeded: true)
        }
        _ = try await first.reserve(model: "pcc", billing: .privateCloudCompute)

        let second = BudgetLedger(url: url, cap: 3)
        #expect(await second.subscriptionCallsUsed == 2)
        #expect(await second.privateCloudComputeCallsUsed == 1)
        _ = try await second.reserve(model: "codex:gpt-6-astra", billing: .subscription)
        await #expect(throws: BudgetError.capReached(used: 3, cap: 3)) {
            _ = try await second.reserve(model: "codex:gpt-6-astra", billing: .subscription)
        }
        #expect(await BudgetLedger(url: url, cap: nil).subscriptionCallsUsed == 3)
    }

    @Test func ledgerCountsFailedCalls() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        let ledger = BudgetLedger(url: url, cap: 10)
        let failed = try await ledger.reserve(model: "claude-code:claude-opus-5-5", billing: .subscription)
        await ledger.settle(failed, succeeded: false)
        #expect(await ledger.subscriptionCallsUsed == 1)

        // A call in flight when the process dies stays counted.
        _ = try await ledger.reserve(model: "claude-code:claude-opus-5-5", billing: .subscription)
        let reloaded = BudgetLedger(url: url, cap: 10)
        #expect(await reloaded.subscriptionCallsUsed == 2)
        let entries = await reloaded.entries
        #expect(entries.map(\.outcome) == [.failed, .inFlight])
    }

    @Test func privateCloudComputeCallsAreNotCapped() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 1)
        for _ in 0..<5 {
            let reservation = try await ledger.reserve(model: "pcc", billing: .privateCloudCompute)
            await ledger.settle(reservation, succeeded: true)
        }
        #expect(await ledger.privateCloudComputeCallsUsed == 5)
        #expect(await ledger.subscriptionCallsUsed == 0)
        _ = try await ledger.reserve(model: "claude-code:claude-sonnet-5", billing: .subscription)
        await #expect(throws: BudgetError.self) {
            _ = try await ledger.reserve(model: "claude-code:claude-sonnet-5", billing: .subscription)
        }
        _ = try await ledger.reserve(model: "pcc", billing: .privateCloudCompute)
    }

    @Test func unreadableLedgerRefusesEveryCall() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        try Data("not json".utf8).write(to: url)
        let ledger = BudgetLedger(url: url, cap: nil)
        await #expect(throws: BudgetError.self) {
            _ = try await ledger.reserve(model: "pcc", billing: .privateCloudCompute)
        }
        #expect(try Data(contentsOf: url) == Data("not json".utf8))
    }

    @Test func manualCallsCount() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 5)
        try await ledger.recordManual(model: "claude-code:claude-sonnet-5", billing: .subscription, note: "probe")
        #expect(await ledger.subscriptionCallsUsed == 1)
        #expect(await ledger.entries.first?.note == "probe")
    }
}
