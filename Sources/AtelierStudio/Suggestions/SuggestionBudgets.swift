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

/// Which layout a room budget or a pin is for: a house, a room's slug and a variant (decisions 1220 and 1221).
public struct SuggestionLayoutKey: Codable, Sendable, Hashable {
    public var house: String
    public var room: String
    public var variant: String

    public init(house: String, room: String, variant: String) {
        self.house = house
        self.room = room
        self.variant = variant
    }

    /// `<house>/<room>/<variant>`, the key of a room budget in `budgets.json`.
    public var key: String { "\(house)/\(room)/\(variant)" }

    /// The key of one of this layout's items.
    public func item(_ itemID: String) -> SuggestionItemKey {
        SuggestionItemKey(house: house, room: room, variant: variant, itemID: itemID)
    }
}

/// `budgets.json`: per item, a budget in US dollars, kept in the studio's own files, never in `Layout` (decision 871),
/// and per room and variant, a room budget (decision 1220). The file is written at version 2 only when it holds a room
/// budget, else at version 1, so an older build keeps reading a file with none.
public struct SuggestionBudgetsFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var budgets: [String: Money]
    /// Keyed by `SuggestionLayoutKey.key`.
    public var roomBudgets: [String: Money]

    public init(budgets: [String: Money] = [:], roomBudgets: [String: Money] = [:]) {
        self.budgets = budgets
        self.roomBudgets = roomBudgets
        self.schemaVersion = roomBudgets.isEmpty ? 1 : 2
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, budgets, roomBudgets
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        budgets = try container.decodeIfPresent([String: Money].self, forKey: .budgets) ?? [:]
        roomBudgets = try container.decodeIfPresent([String: Money].self, forKey: .roomBudgets) ?? [:]
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(roomBudgets.isEmpty ? 1 : 2, forKey: .schemaVersion)
        try container.encode(budgets, forKey: .budgets)
        if !roomBudgets.isEmpty { try container.encode(roomBudgets, forKey: .roomBudgets) }
    }
}

extension SuggestionStore {
    /// The budget for `item`, nil when none is set.
    public func budget(for item: SuggestionItemKey) throws(SuggestionStoreError) -> Money? {
        try readBudgets().budgets[item.key]
    }

    /// Sets the budget for `item`, or removes it when `budget` is nil; under the store's lock, written whole.
    public func setBudget(_ budget: Money?, for item: SuggestionItemKey) throws(SuggestionStoreError) {
        try updateBudgets(checking: budget) { $0.budgets[item.key] = budget }
    }

    /// The room budget for `layout`, nil when none is set (decision 1220).
    public func roomBudget(for layout: SuggestionLayoutKey) throws(SuggestionStoreError) -> Money? {
        try readBudgets().roomBudgets[layout.key]
    }

    /// The budgets of `layout`'s items, by item ID, and its room budget, in one read of the file.
    public func budgets(
        for layout: SuggestionLayoutKey
    ) throws(SuggestionStoreError) -> (items: [String: Money], room: Money?) {
        let file = try readBudgets()
        let prefix = layout.key + "/"
        var items: [String: Money] = [:]
        for (key, budget) in file.budgets where key.hasPrefix(prefix) {
            items[String(key.dropFirst(prefix.count))] = budget
        }
        return (items, file.roomBudgets[layout.key])
    }

    /// Removes the room budget of `layout`, a `SuggestionLayoutKey.key`, and every budget whose key starts with
    /// `prefix`, an item's or a layout's; the file is written only when it holds one.
    func removeBudgets(layout: String?, under prefix: String) throws(SuggestionStoreError) {
        func isGone(_ key: String) -> Bool { key == layout || key.hasPrefix(prefix) }
        let file = try readBudgets()
        guard file.budgets.keys.contains(where: isGone) || file.roomBudgets.keys.contains(where: isGone) else { return }
        try updateBudgets(checking: nil) { file in
            file.budgets = file.budgets.filter { !isGone($0.key) }
            file.roomBudgets = file.roomBudgets.filter { !isGone($0.key) }
        }
    }

    /// Sets the room budget for `layout`, or removes it when `budget` is nil; under the store's lock, written whole.
    public func setRoomBudget(_ budget: Money?, for layout: SuggestionLayoutKey) throws(SuggestionStoreError) {
        try updateBudgets(checking: budget) { $0.roomBudgets[layout.key] = budget }
    }

    private func updateBudgets(
        checking budget: Money?, _ change: (inout SuggestionBudgetsFile) -> Void
    ) throws(SuggestionStoreError) {
        if let budget, budget.currency != "USD" || budget.amount <= 0 {
            throw .unwritable(path: budgetsFile.path, reason: "a budget is a positive amount in US dollars")
        }
        try rewriteBudgets { file in
            change(&file)
            return true
        }
    }

    /// `moveChoices`'s change of `budgets.json`, when there is one.
    func moveBudgets(_ change: (inout SuggestionBudgetsFile) -> Bool) throws(SuggestionStoreError) {
        guard FileManager.default.fileExists(atPath: budgetsFile.path) else { return }
        try rewriteBudgets(change)
    }

    /// Reads the file, changes it and, when `change` says it did, writes it whole, under the store's lock.
    private func rewriteBudgets(_ change: (inout SuggestionBudgetsFile) -> Bool) throws(SuggestionStoreError) {
        try withLock { () throws(SuggestionStoreError) in
            var file = try readBudgets()
            guard change(&file) else { return }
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
