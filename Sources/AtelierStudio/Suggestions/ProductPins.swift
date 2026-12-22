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
    /// pins and its room budget, so a new one of the same name starts with neither (decisions 1220 and 1221). Each file
    /// is written only when it holds one of them, and one that cannot be read or written is left as it is.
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
        try? removeRoomBudgets { key in key == layout || (layout == nil && key.hasPrefix(prefix)) }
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
