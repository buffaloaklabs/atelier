import AtelierCore
import Foundation

/// Writes a catalog file (decision 910): a header line, then one line per product, each compact JSON with sorted keys
/// through the contract's coders, so the same snapshot always has the same bytes.
public enum CatalogWriter {
    /// The whole file: `header`, then `products` in order, each line ended by a line feed.
    public static func encode(header: CatalogHeader, products: [CatalogProduct]) throws -> Data {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for line in [CatalogLine.header(header)] + products.map({ CatalogLine.product($0) }) {
            data.append(try encoder.encode(line))
            data.append(0x0A)
        }
        return data
    }

    /// The bytes of `product`'s line, without its line feed; `nil` when it cannot be encoded.
    public static func lineBytes(of product: CatalogProduct) -> Int? {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(CatalogLine.product(product)))?.count
    }

    /// Writes `data` to `file` through a temporary file in the same folder, flushed, then a rename, so a reader sees the
    /// old file or the new one and a failure leaves no partial file named like a catalog.
    public static func write(_ data: Data, to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appending(path: ".\(file.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        do {
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            guard rename(temporary.path, file.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }
}

extension CatalogTerms {
    /// The terms a header carries, from the effective terms a run applies.
    public init(_ terms: SuggestionSourceTerms) {
        self.init(
            mayStoreProducts: terms.mayStoreProducts, mayKeepPhotos: terms.mayKeepPhotos,
            mayKeepModels: terms.mayKeepModels, mayShowInApp: terms.mayShowInApp, refreshDays: terms.refreshDays,
            removalDeadlineDays: terms.removalDeadlineDays, automatedAccess: terms.automatedAccess,
            attribution: terms.attribution)
    }
}
