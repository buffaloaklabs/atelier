#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierEvals
    import Foundation
    import Testing

    @testable import AtelierStudioModels

    /// A paid generation is counted in dollars, never in a launch's count of model calls (decision 441).
    struct GenerationSpendingLaunchTests {
        @Test func generationSpendingIsNotCountedPerLaunch() async throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let ledgerURL = directory.appending(path: "evals/ledger.json")
            let budget = StudioCallBudget(
                ledgerURL: ledgerURL, launchCap: 1,
                descriptor: { name in throw BudgetError.unusable(path: name, reason: "made up") }, modelNames: [])
            let ledger = BudgetLedger(url: ledgerURL, cap: nil)
            _ = try await ledger.reserveSpending(
                model: "tripo", estimate: Decimal(string: "0.30")!, monthlyCap: 10, calendar: .current)
            #expect(budget.sinceLaunch == 0)
            let tally = try await budget.tally()
            #expect(tally.api == 1 && tally.sinceLaunch == 0)
        }
    }
#endif
