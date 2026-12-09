#if os(macOS)
    import AtelierCore
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierListing

    /// Paid generation in a temporary ledger, capped in dollars (decision 441).
    struct LedgerGenerationSpendingTests {
        @Test func reservesSettlesAndReleases() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let ledger = BudgetLedger(url: folder.appending(path: "ledger.json"), cap: nil)
            let spending = LedgerGenerationSpending(
                ledger: ledger, settings: { GenerationSettings(monthlyCapUSD: 1) })
            let estimate = Money(amount: Decimal(string: "0.40")!, currency: "USD")
            let first = try await spending.reserve(estimate: estimate, service: "tripo")
            let second = try await spending.reserve(estimate: estimate, service: "tripo")
            await #expect(
                throws: SpendingError.capReached(
                    "This month's generations come to $0.80 of the $1.00 cap; this one would cost $0.40.")
            ) {
                _ = try await spending.reserve(estimate: estimate, service: "tripo")
            }
            await spending.settle(first, cost: Money(amount: Decimal(string: "0.30")!, currency: "USD"))
            await spending.release(second)
            #expect(try await spending.monthToDate().words == "$0.30")
            let entries = try await ledger.entries
            #expect(entries.count == 1)
            #expect(entries.first?.billing == .api)
            #expect(entries.first?.costUSD == Decimal(string: "0.30"))
            #expect(try await ledger.subscriptionCallsUsed == 0)
        }
    }
#endif
