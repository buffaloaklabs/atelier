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
            file.schemaVersion = ProductPinsFile.currentSchemaVersion
            do {
                try (ContractCoding.encoder.encode(file) + Data("\n".utf8)).write(to: pinsFile, options: .atomic)
            } catch {
                throw SuggestionStoreError.unwritable(path: pinsFile.path, reason: error.localizedDescription)
            }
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
