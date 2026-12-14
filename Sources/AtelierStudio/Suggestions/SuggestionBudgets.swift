import AtelierCore
import Foundation

/// Which item a budget is for: a house, a room's slug, a variant and an item's ID (the suggestions design, 5.6).
public struct SuggestionItemKey: Codable, Sendable, Hashable {
    public var house: String
    public var room: String
    public var variant: String
    public var itemID: String

    public init(house: String, room: String, variant: String, itemID: String) {
        self.house = house
        self.room = room
        self.variant = variant
        self.itemID = itemID
    }

    /// `<house>/<room>/<variant>/<item>`, the key in `budgets.json`.
    public var key: String { "\(house)/\(room)/\(variant)/\(itemID)" }
}

/// `budgets.json`: per item, a budget in US dollars, kept in the studio's own files, never in `Layout` (decision 871).
public struct SuggestionBudgetsFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var budgets: [String: Money]

    public init(budgets: [String: Money] = [:]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.budgets = budgets
    }
}

extension SuggestionStore {
    /// The budget for `item`, nil when none is set.
    public func budget(for item: SuggestionItemKey) throws(SuggestionStoreError) -> Money? {
        try readBudgets().budgets[item.key]
    }

    /// Sets the budget for `item`, or removes it when `budget` is nil; under the store's lock, written whole.
    public func setBudget(_ budget: Money?, for item: SuggestionItemKey) throws(SuggestionStoreError) {
        if let budget, budget.currency != "USD" || budget.amount <= 0 {
            throw .unwritable(path: budgetsFile.path, reason: "a budget is a positive amount in US dollars")
        }
        try withLock { () throws(SuggestionStoreError) in
            var file = try readBudgets()
            file.budgets[item.key] = budget
            do {
                try (ContractCoding.encoder.encode(file) + Data("\n".utf8)).write(to: budgetsFile, options: .atomic)
            } catch {
                throw SuggestionStoreError.unwritable(path: budgetsFile.path, reason: error.localizedDescription)
            }
        }
    }

    private func readBudgets() throws(SuggestionStoreError) -> SuggestionBudgetsFile {
        guard FileManager.default.fileExists(atPath: budgetsFile.path) else { return SuggestionBudgetsFile() }
        do {
            let file = try ContractCoding.decoder.decode(
                SuggestionBudgetsFile.self, from: Data(contentsOf: budgetsFile))
            if file.schemaVersion > SuggestionBudgetsFile.currentSchemaVersion {
                throw SuggestionStoreError.newerVersion(path: budgetsFile.path, version: file.schemaVersion)
            }
            return file
        } catch let error as SuggestionStoreError {
            throw error
        } catch {
            throw .unreadable(path: budgetsFile.path, reason: error.localizedDescription)
        }
    }
}
