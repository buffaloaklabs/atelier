import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The ledger's dollars: paid generations capped per calendar month (decision 441).
struct BudgetLedgerDollarTests {
    private static let losAngeles: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private static func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    private static func dollars(_ text: String) -> Decimal { Decimal(string: text)! }

    @Test func ledgerWithoutCostsIsByteIdentical() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        let ledger = BudgetLedger(url: url, cap: nil)
        let reservation = try await ledger.reserve(model: "a", billing: .subscription)
        await ledger.settle(reservation, succeeded: true)
        let before = try Data(contentsOf: url)
        #expect(!String(decoding: before, as: UTF8.self).contains("USD"))
        // A change that finds nothing rewrites the file as it was.
        await ledger.release(BudgetLedger.Reservation(id: UUID(), model: "none", billing: .api))
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func capCountsSettledCostsAndInFlightEstimates() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let now = Self.date("2026-12-09T18:00:00Z")
        let calendar = Self.losAngeles
        let settled = try await ledger.reserveSpending(
            model: "tripo", estimate: Self.dollars("9.50"), monthlyCap: 10, calendar: calendar, now: now)
        await ledger.settle(settled, succeeded: true, cost: Self.dollars("9.40"))
        _ = try await ledger.reserveSpending(
            model: "tripo", estimate: Self.dollars("0.30"), monthlyCap: 10, calendar: calendar, now: now)
        _ = try await ledger.reserveSpending(
            model: "tripo", estimate: Self.dollars("0.30"), monthlyCap: 10, calendar: calendar, now: now)
        #expect(try await ledger.monthSpending(calendar: calendar, now: now) == Self.dollars("10.00"))
        await #expect(throws: BudgetError.monthlyCapReached(spent: 10, estimate: Self.dollars("0.30"), cap: 10)) {
            _ = try await ledger.reserveSpending(
                model: "tripo", estimate: Self.dollars("0.30"), monthlyCap: 10, calendar: calendar, now: now)
        }
        #expect(try await ledger.apiCallsUsed == 3)
    }

    @Test func refusalNamesSpendAndCap() {
        let error = BudgetError.monthlyCapReached(spent: Self.dollars("9.70"), estimate: Self.dollars("0.30"), cap: 10)
        #expect(
            error.description
                == "This month's generations come to $9.70 of the $10.00 cap; this one would cost $0.30.")
    }

    @Test func newMonthStartsAtZero() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let calendar = Self.losAngeles
        // Nov 30, 23:59 and Dec 1, 00:01 in Los Angeles.
        let november = Self.date("2026-12-01T07:59:00Z")
        let december = Self.date("2026-12-01T08:01:00Z")
        let old = try await ledger.reserveSpending(
            model: "tripo", estimate: Self.dollars("9.90"), monthlyCap: 10, calendar: calendar, now: november)
        await ledger.settle(old, succeeded: true, cost: Self.dollars("9.90"))
        #expect(try await ledger.monthSpending(calendar: calendar, now: december) == 0)
        _ = try await ledger.reserveSpending(
            model: "tripo", estimate: Self.dollars("0.40"), monthlyCap: 10, calendar: calendar, now: december)
    }

    @Test func unreadableLedgerRefuses() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "ledger.json")
        try Data("not a ledger".utf8).write(to: url)
        let ledger = BudgetLedger(url: url, cap: nil)
        await #expect {
            _ = try await ledger.reserveSpending(
                model: "tripo", estimate: Self.dollars("0.30"), monthlyCap: 10, calendar: Self.losAngeles)
        } throws: { error in
            if case .unusable = error as? BudgetError { return true }
            return false
        }
        await #expect(throws: BudgetError.self) { try await ledger.monthSpending(calendar: Self.losAngeles) }
        #expect(try Data(contentsOf: url) == Data("not a ledger".utf8))
    }
}
