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

    /// Show Again adds a line and holds under its own style alone; a later dismissal hides the product once more
    /// (decision 2100).
    @Test func aProductShownAgainIsHiddenNoLonger() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.dismiss(productID: "made-up-1", profileID: "japandi")
        try store.dismiss(productID: "made-up-1", profileID: nil)
        try store.dismiss(productID: "made-up-2", profileID: "japandi")
        let before = try Data(contentsOf: store.feedbackFile)
        try store.showAgain(productID: "made-up-1", profileID: "japandi")
        #expect(try store.dismissed(profileID: "japandi") == ["made-up-2"])
        #expect(try store.dismissed(profileID: nil) == ["made-up-1"])
        #expect(try Data(contentsOf: store.feedbackFile).starts(with: before))
        try store.dismiss(productID: "made-up-1", profileID: "japandi")
        #expect(try store.dismissed(profileID: "japandi") == ["made-up-1", "made-up-2"])
    }

    /// A build from before Show Again reads its line as the dismissal made twice: the file is not refused, no other
    /// line is lost, and the product stays hidden there.
    @Test func anOlderBuildReadsShowAgainAsADismissal() throws {
        struct OlderLine: Codable {
            var schemaVersion: Int
            var productID: String
            var profileID: String
            var date: Date
        }
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.dismiss(productID: "made-up-1", profileID: nil)
        try store.showAgain(productID: "made-up-1", profileID: nil)
        try store.dismiss(productID: "made-up-2", profileID: nil)
        let read = try JSONLines.reading(OlderLine.self, from: store.feedbackFile)
        #expect(read.lines.map(\.productID) == ["made-up-1", "made-up-1", "made-up-2"])
        #expect(read.skippedLines.isEmpty)
        // A dismissal's own line is what it was.
        let first = String(decoding: try Data(contentsOf: store.feedbackFile), as: UTF8.self).split(separator: "\n")[0]
        #expect(!first.contains("shownAgain"))
    }

    static let good = SuggestionLayoutKey(house: "h", room: "living-rect", variant: "good")

    @Test func aRoomBudgetIsKeptPerLayoutAndClearedWithNil() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.setRoomBudget(Money(amount: 5500, currency: "USD"), for: Self.good)
        #expect(try store.roomBudget(for: Self.good) == Money(amount: 5500, currency: "USD"))
        let other = SuggestionLayoutKey(house: "h", room: "living-rect", variant: "no-lamps")
        #expect(try store.roomBudget(for: other) == nil)
        try store.setRoomBudget(nil, for: Self.good)
        #expect(try store.roomBudget(for: Self.good) == nil)
    }

    @Test func aFileWithoutRoomBudgetsStaysAtVersionOne() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.setBudget(Money(amount: 2000, currency: "USD"), for: Self.key)
        let data = try Data(contentsOf: store.budgetsFile)
        let file = try ContractCoding.decoder.decode(SuggestionBudgetsFile.self, from: data)
        #expect(file.schemaVersion == 1)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["roomBudgets"] == nil)
        #expect(object["schemaVersion"] as? Int == 1)
    }

    @Test func aRoomBudgetRaisesTheFileToVersionTwoAndAVersionOneFileReads() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let versionOne = """
            {"budgets": {"\(Self.key.key)": {"amount": 2000, "currency": "USD"}}, "schemaVersion": 1}
            """
        try Data(versionOne.utf8).write(to: store.budgetsFile)
        #expect(try store.budget(for: Self.key) == Money(amount: 2000, currency: "USD"))
        try store.setRoomBudget(Money(amount: 5500, currency: "USD"), for: Self.good)
        let file = try ContractCoding.decoder.decode(
            SuggestionBudgetsFile.self, from: Data(contentsOf: store.budgetsFile))
        #expect(file.schemaVersion == 2)
        #expect(file.roomBudgets[Self.good.key] == Money(amount: 5500, currency: "USD"))
        #expect(try store.budget(for: Self.key) == Money(amount: 2000, currency: "USD"))
        try store.setRoomBudget(nil, for: Self.good)
        let cleared = try ContractCoding.decoder.decode(
            SuggestionBudgetsFile.self, from: Data(contentsOf: store.budgetsFile))
        #expect(cleared.schemaVersion == 1)
    }

    @Test func aNewerBudgetsFileIsRefused() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data(#"{"budgets": {}, "roomBudgets": {}, "schemaVersion": 3}"#.utf8).write(to: store.budgetsFile)
        #expect(throws: SuggestionStoreError.newerVersion(path: store.budgetsFile.path, version: 3)) {
            try store.roomBudget(for: Self.good)
        }
        #expect(throws: SuggestionStoreError.newerVersion(path: store.budgetsFile.path, version: 3)) {
            try store.setRoomBudget(Money(amount: 5500, currency: "USD"), for: Self.good)
        }
    }

    @Test func aRoomBudgetMustBePositiveDollars() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        for money in [Money(amount: 0, currency: "USD"), Money(amount: 10, currency: "EUR")] {
            #expect {
                try store.setRoomBudget(money, for: Self.good)
            } throws: { error in
                guard case .unwritable = error as? SuggestionStoreError else { return false }
                return true
            }
        }
        #expect(try store.roomBudget(for: Self.good) == nil)
    }
}
