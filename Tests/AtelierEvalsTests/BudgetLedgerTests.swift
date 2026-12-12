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
        #expect(try await second.subscriptionCallsUsed == 2)
        #expect(try await second.privateCloudComputeCallsUsed == 1)
        _ = try await second.reserve(model: "codex:gpt-6-astra", billing: .subscription)
        await #expect(throws: BudgetError.capReached(used: 3, cap: 3)) {
            _ = try await second.reserve(model: "codex:gpt-6-astra", billing: .subscription)
        }
        #expect(try await BudgetLedger(url: url, cap: nil).subscriptionCallsUsed == 3)
    }

    @Test func twoLedgersOnOneFileHoldTheCap() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        // Two instances stand in for two processes: each keeps its own state, and only the file is shared.
        let ledgers = [BudgetLedger(url: url, cap: 5), BudgetLedger(url: url, cap: 5)]
        let granted = await withTaskGroup(of: Bool.self) { group in
            for index in 0..<10 {
                group.addTask {
                    (try? await ledgers[index % 2].reserve(model: "codex:gpt-6-astra", billing: .subscription)) != nil
                }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(granted == 5)
        #expect(try await BudgetLedger(url: url, cap: 5).subscriptionCallsUsed == 5)
        #expect(try await ledgers[0].subscriptionCallsUsed == 5)
        #expect(try await ledgers[1].entries.count == 5)
    }

    @Test func settlingThroughOneLedgerKeepsTheOthersEntries() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        let first = BudgetLedger(url: url, cap: nil)
        let second = BudgetLedger(url: url, cap: nil)
        let a = try await first.reserve(model: "a", billing: .subscription)
        let b = try await second.reserve(model: "b", billing: .subscription)
        await first.settle(a, succeeded: true)
        await second.settle(b, succeeded: false)
        let entries = try await BudgetLedger(url: url, cap: nil).entries
        #expect(entries.map(\.model) == ["a", "b"])
        #expect(entries.map(\.outcome) == [.succeeded, .failed])
    }

    @Test func ledgerCountsFailedCalls() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        let ledger = BudgetLedger(url: url, cap: 10)
        let failed = try await ledger.reserve(model: "claude-code:claude-opus-5-5", billing: .subscription)
        await ledger.settle(failed, succeeded: false)
        #expect(try await ledger.subscriptionCallsUsed == 1)

        // A call in flight when the process dies stays counted.
        _ = try await ledger.reserve(model: "claude-code:claude-opus-5-5", billing: .subscription)
        let reloaded = BudgetLedger(url: url, cap: 10)
        #expect(try await reloaded.subscriptionCallsUsed == 2)
        let entries = try await reloaded.entries
        #expect(entries.map(\.outcome) == [.failed, .inFlight])
    }

    @Test func releasedReservationIsNotCounted() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 1)
        let unused = try await ledger.reserve(model: "m", billing: .subscription)
        await ledger.release(unused)
        #expect(try await ledger.subscriptionCallsUsed == 0)
        #expect(try await ledger.entries.isEmpty)
        _ = try await ledger.reserve(model: "m", billing: .subscription)
    }

    @Test func privateCloudComputeCallsAreNotCapped() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 1)
        for _ in 0..<5 {
            let reservation = try await ledger.reserve(model: "pcc", billing: .privateCloudCompute)
            await ledger.settle(reservation, succeeded: true)
        }
        #expect(try await ledger.privateCloudComputeCallsUsed == 5)
        #expect(try await ledger.subscriptionCallsUsed == 0)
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
        // The counts are unknown, not zero.
        await #expect(throws: BudgetError.self) { _ = try await ledger.subscriptionCallsUsed }
        await #expect(throws: BudgetError.self) { _ = try await ledger.entries }
        #expect(try Data(contentsOf: url) == Data("not json".utf8))
    }

    @Test func manualCallsCount() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 5)
        try await ledger.recordManual(model: "claude-code:claude-sonnet-5", billing: .subscription, note: "probe")
        #expect(try await ledger.subscriptionCallsUsed == 1)
        #expect(try await ledger.entries.first?.note == "probe")
    }

    @Test func countedAccountingSettlesAndReleasesInTheLedger() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 2)
        let accounting = CallAccounting.counted(in: ledger)
        let succeeded = try await accounting.begin("critic", .subscription)
        await succeeded(true)
        let released = try await accounting.begin("critic", .subscription)
        await released(nil)
        let failed = try await accounting.begin("critic", .subscription)
        await failed(false)
        #expect(try await ledger.entries.map(\.outcome) == [.succeeded, .failed])
        await #expect(throws: BudgetError.capReached(used: 2, cap: 2)) {
            _ = try await accounting.begin("critic", .subscription)
        }
    }

    /// A pass of calls is two entries, succeeded and failed, each counting its calls (decision 781).
    @Test func aPassEntryCountsItsCalls() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 1)
        try await ledger.recordPass(
            model: "pcc", billing: .privateCloudCompute, calls: 240, failed: 3, note: "bakeoff arm1-c2")
        #expect(try await ledger.privateCloudComputeCallsUsed == 240)
        let entries = try await ledger.entries
        #expect(entries.count == 2)
        #expect(entries.map(\.outcome) == [.succeeded, .failed])
        #expect(entries.map(\.calls) == [237, 3])
        #expect(entries.allSatisfy { $0.note == "bakeoff arm1-c2" })

        // No failed entry when nothing failed, and the subscription cap does not refuse a pass.
        try await ledger.recordPass(model: "pcc", billing: .privateCloudCompute, calls: 10, failed: 0, note: "x")
        #expect(try await ledger.entries.count == 3)
        #expect(try await ledger.privateCloudComputeCallsUsed == 250)
    }

    /// A ledger written before `calls` existed reads back with every entry counting one.
    @Test func entriesWithoutCallsCountOne() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        let old = """
            {
              "apiCalls" : 0,
              "entries" : [
                {
                  "billing" : "privateCloudCompute",
                  "id" : "8C5F3C3E-62B5-4C49-9E2A-4A1D4F7B2A10",
                  "model" : "pcc",
                  "outcome" : "succeeded",
                  "reservedAt" : "2026-12-01T10:00:00.000Z"
                },
                {
                  "billing" : "subscription",
                  "id" : "0E6C2B71-4D8E-4C5B-8B51-6B5B0E3B9F21",
                  "model" : "codex:gpt-6-astra",
                  "outcome" : "failed",
                  "reservedAt" : "2026-12-01T10:01:00.000Z"
                }
              ],
              "privateCloudComputeCalls" : 1,
              "schemaVersion" : 1,
              "subscriptionCalls" : 1
            }
            """
        try Data(old.utf8).write(to: url)
        let ledger = BudgetLedger(url: url, cap: nil)
        #expect(try await ledger.privateCloudComputeCallsUsed == 1)
        #expect(try await ledger.subscriptionCallsUsed == 1)
        #expect(try await ledger.entries.map(\.calls) == [nil, nil])
        // A new write keeps the old entries' counts.
        try await ledger.recordManual(model: "pcc", billing: .privateCloudCompute, note: "probe")
        #expect(try await ledger.privateCloudComputeCallsUsed == 2)
    }

    @Test func onDeviceCallsAreCountedApart() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        let ledger = BudgetLedger(url: url, cap: 1)
        try await ledger.recordPass(model: "on-device", billing: .onDevice, calls: 1240, failed: 0, note: "arm3")
        #expect(try await ledger.onDeviceCallsUsed == 1240)
        #expect(try await ledger.privateCloudComputeCallsUsed == 0)
        #expect(try await ledger.subscriptionCallsUsed == 0)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(written?["onDeviceCalls"] as? Int == 1240)
    }
}
