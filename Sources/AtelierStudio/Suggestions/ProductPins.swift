import AtelierCore
import Foundation

/// `plans.json`: per item, the product the owner pinned to it, kept in the studio's own files, never in `Layout`
/// (decision 1221). Keys are `SuggestionItemKey.key`, values product IDs.
public struct ProductPinsFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var pins: [String: String]

    public init(pins: [String: String] = [:]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.pins = pins
    }
}

extension SuggestionStore {
    /// Item ID → product ID, for one layout.
    public func pins(for layout: SuggestionLayoutKey) throws(SuggestionStoreError) -> [String: String] {
        let prefix = layout.key + "/"
        var result: [String: String] = [:]
        for (key, productID) in try readPins().pins where key.hasPrefix(prefix) {
            let itemID = String(key.dropFirst(prefix.count))
            if !itemID.isEmpty, !itemID.contains("/") { result[itemID] = productID }
        }
        return result
    }

    /// Sets or (nil) removes the pin of `item`; under the store's lock, the file written whole. Pins of the same layout
    /// whose item is not in `itemIDs` are deleted in the same write (decision 1221).
    public func setPin(_ productID: String?, for item: SuggestionItemKey, keepingItems itemIDs: Set<String>)
        throws(SuggestionStoreError)
    {
        let layout = SuggestionLayoutKey(house: item.house, room: item.room, variant: item.variant)
        let prefix = layout.key + "/"
        try withLock { () throws(SuggestionStoreError) in
            var file = try readPins()
            file.pins = file.pins.filter { key, _ in
                guard key.hasPrefix(prefix) else { return true }
                let itemID = String(key.dropFirst(prefix.count))
                return itemID.contains("/") || itemIDs.contains(itemID)
            }
            file.pins[item.key] = productID
            try writePins(file)
        }
    }

    /// The pins a plan is built with, and why `plans.json` was left out when it cannot be read or was written by a
    /// newer Drawing Room: the plan is then built without pins, and the file is never written over (decision 1221).
    public func pinsForMatching(_ layout: SuggestionLayoutKey) -> (pins: [String: String], problem: String?) {
        do throws(SuggestionStoreError) {
            return (try pins(for: layout), nil)
        } catch {
            return ([:], SuggestionText.pinsIgnored(error))
        }
    }

    /// Deletes each of `pins` (item ID to product ID) that `layout`'s item still has, in one write, and returns those
    /// it deleted: a pin set to another product since is kept (decision 1231).
    @discardableResult
    public func removePins(
        _ pins: [String: String], of layout: SuggestionLayoutKey
    ) throws(SuggestionStoreError) -> [String: String] {
        guard !pins.isEmpty else { return [:] }
        return try withLock { () throws(SuggestionStoreError) -> [String: String] in
            var file = try readPins()
            let removed = pins.filter { file.pins[layout.item($0.key).key] == $0.value }
            guard !removed.isEmpty else { return [:] }
            for itemID in removed.keys { file.pins[layout.item(itemID).key] = nil }
            try writePins(file)
            return removed
        }
    }

    /// Forgets what was chosen for a deleted layout, or, with no `variant`, for every layout of a deleted room: its
    /// pins, its room budget and its items' budgets, so a new one of the same name starts with none (decisions 1220,
    /// 1221 and 1485). Each file is written only when it holds one of them, and one that cannot be read or written is
    /// left as it is.
    public func forgetChoices(house: String, room: String, variant: String? = nil) {
        let layout = variant.map { SuggestionLayoutKey(house: house, room: room, variant: $0).key }
        let prefix = (layout ?? "\(house)/\(room)") + "/"
        if FileManager.default.fileExists(atPath: pinsFile.path) {
            try? withLock { () throws(SuggestionStoreError) in
                var file = try readPins()
                let count = file.pins.count
                file.pins = file.pins.filter { !$0.key.hasPrefix(prefix) }
                if file.pins.count != count { try writePins(file) }
            }
        }
        try? removeBudgets(layout: layout, under: prefix)
    }

    /// The house's folder was moved and is called `house` in place of `old`: what was chosen for the rooms it lists, their
    /// pins, room budgets and items' budgets, is kept under the new name (decision 1937). A room the house does not list
    /// keeps its choices where they are, and so does one whose key is taken already under the new name, as when another
    /// house of that name chose first. Each file is written only when it changes; both are tried before a failure is
    /// thrown.
    public func moveChoices(
        fromHouse old: String, to house: String, rooms: [String]
    ) throws(SuggestionStoreError) {
        guard old != house, !rooms.isEmpty else { return }
        let prefixes = rooms.map { "\(old)/\($0)/" }
        func moved<Value>(_ choices: [String: Value]) -> [String: Value]? {
            var result = choices
            var changed = false
            for (key, value) in choices where prefixes.contains(where: { key.hasPrefix($0) }) {
                let next: String = house + key.dropFirst(old.count)
                guard choices[next] == nil else { continue }
                result[key] = nil
                result[next] = value
                changed = true
            }
            return changed ? result : nil
        }
        var failure: SuggestionStoreError?
        if FileManager.default.fileExists(atPath: pinsFile.path) {
            do throws(SuggestionStoreError) {
                try withLock { () throws(SuggestionStoreError) in
                    var file = try readPins()
                    guard let pins = moved(file.pins) else { return }
                    file.pins = pins
                    try writePins(file)
                }
            } catch {
                failure = error
            }
        }
        do throws(SuggestionStoreError) {
            try moveBudgets { file in
                let items = moved(file.budgets)
                let layouts = moved(file.roomBudgets)
                file.budgets = items ?? file.budgets
                file.roomBudgets = layouts ?? file.roomBudgets
                return items != nil || layouts != nil
            }
        } catch {
            failure = failure ?? error
        }
        if let failure { throw failure }
    }

    private func writePins(_ pins: ProductPinsFile) throws(SuggestionStoreError) {
        var file = pins
        file.schemaVersion = ProductPinsFile.currentSchemaVersion
        do {
            try (ContractCoding.encoder.encode(file) + Data("\n".utf8)).write(to: pinsFile, options: .atomic)
        } catch {
            throw SuggestionStoreError.unwritable(path: pinsFile.path, reason: error.localizedDescription)
        }
    }

    private func readPins() throws(SuggestionStoreError) -> ProductPinsFile {
        guard FileManager.default.fileExists(atPath: pinsFile.path) else { return ProductPinsFile() }
        do {
            let file = try ContractCoding.decoder.decode(ProductPinsFile.self, from: Data(contentsOf: pinsFile))
            if file.schemaVersion > ProductPinsFile.currentSchemaVersion {
                throw SuggestionStoreError.newerVersion(path: pinsFile.path, version: file.schemaVersion)
            }
            return file
        } catch let error as SuggestionStoreError {
            throw error
        } catch {
            throw .unreadable(path: pinsFile.path, reason: error.localizedDescription)
        }
    }
}
