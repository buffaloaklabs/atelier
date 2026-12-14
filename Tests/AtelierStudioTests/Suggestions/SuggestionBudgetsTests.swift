import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Per-item budgets and dismissals in the studio's own files (decision 871).
struct SuggestionBudgetsTests {
    static let key = SuggestionItemKey(house: "made-up-house", room: "living-rect", variant: "good", itemID: "sofa-1")

    @Test func budgetRoundTripsAndClearingRemovesTheEntry() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(try store.budget(for: Self.key) == nil)
        try store.setBudget(Money(amount: 2000, currency: "USD"), for: Self.key)
        #expect(try store.budget(for: Self.key) == Money(amount: 2000, currency: "USD"))
        try store.setBudget(nil, for: Self.key)
        #expect(try store.budget(for: Self.key) == nil)
        let text = try String(contentsOf: store.budgetsFile, encoding: .utf8)
        #expect(!text.contains("sofa-1"))
    }

    @Test func aBudgetIsInDollars() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(throws: SuggestionStoreError.self) {
            try store.setBudget(Money(amount: 2000, currency: "CAD"), for: Self.key)
        }
    }

    @Test func budgetsSurviveTwoWriters() async throws {
        let data = try temporaryDirectory()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<8 {
                group.addTask {
                    let key = SuggestionItemKey(house: "h", room: "r", variant: "v", itemID: "item-\(index)")
                    try? SuggestionStore(dataDirectory: data).setBudget(
                        Money(amount: Decimal(100 + index), currency: "USD"), for: key)
                }
            }
        }
        let store = SuggestionStore(dataDirectory: data)
        for index in 0..<8 {
            let key = SuggestionItemKey(house: "h", room: "r", variant: "v", itemID: "item-\(index)")
            #expect(try store.budget(for: key) == Money(amount: Decimal(100 + index), currency: "USD"))
        }
    }

    @Test func aDismissalHidesUnderItsProfileOnly() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.dismiss(productID: "made-up-1", profileID: "japandi")
        try store.dismiss(productID: "made-up-2", profileID: nil)
        #expect(try store.dismissed(profileID: "japandi") == ["made-up-1"])
        #expect(try store.dismissed(profileID: nil) == ["made-up-2"])
        #expect(try store.dismissed(profileID: "mid-century-modern").isEmpty)
    }
}
