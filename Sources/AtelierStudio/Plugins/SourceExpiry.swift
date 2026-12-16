import AtelierCore
import Foundation

extension ProductSourceRef {
    /// Whether this entry's terms-set lifetime has ended at `now`: its `expiresAt`, inclusive. An entry with no
    /// `expiresAt` (no refresh limit, or read before stamps existed) never expires (decision 913).
    public func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }
}

/// Where the index's products are filtered for the studio and the CLI (decisions 874 and 913).
public enum SuggestionSources {
    /// The products with at least one source entry that has not expired at `now`; with `includeExpired`, all of them.
    /// The CLI's filter: it applies no terms, since the CLI lists what the studio may not show (decision 874).
    public static func unexpired(
        _ products: [SuggestionProduct], now: Date, includeExpired: Bool = false
    ) -> [SuggestionProduct] {
        guard !includeExpired else { return products }
        return products.filter { product in product.sources.contains { !$0.isExpired(at: now) } }
    }

    /// The products the studio may show: with an unexpired entry (unless `includeExpired`) whose source is in
    /// `registry` and whose terms the studio may show, which is to say shown in the app (decisions 913 and 951); an
    /// attribution the terms require is displayed with the product.
    public static func showable(
        _ products: [SuggestionProduct], registry: SourceRegistry, now: Date, includeExpired: Bool = false
    ) -> [SuggestionProduct] {
        products.filter { product in
            product.sources.contains { entry in
                (includeExpired || !entry.isExpired(at: now))
                    && registry.source(id: entry.source)?.terms.showableInStudio == true
            }
        }
    }
}

/// What a purge or a removal deleted (decision 913).
public struct SourcePurgeSummary: Sendable, Equatable {
    public var productsDropped: Int
    public var sourceEntriesDropped: Int
    public var filesDeleted: Int
    public var photosDeleted: Int
    public var judgmentsDeleted: Int

    public init(
        productsDropped: Int = 0, sourceEntriesDropped: Int = 0, filesDeleted: Int = 0, photosDeleted: Int = 0,
        judgmentsDeleted: Int = 0
    ) {
        self.productsDropped = productsDropped
        self.sourceEntriesDropped = sourceEntriesDropped
        self.filesDeleted = filesDeleted
        self.photosDeleted = photosDeleted
        self.judgmentsDeleted = judgmentsDeleted
    }

    /// Whether nothing was deleted.
    public var isEmpty: Bool { self == SourcePurgeSummary() }
}

extension SuggestionStore {
    /// Drops every source entry that its terms say must go at `now`, and each product left with none, with its photos
    /// and judgment lines; deletes a source's catalog files when every one of its entries went. An entry is past its
    /// refresh deadline when it has expired (`ProductSourceRef.isExpired(at:)`), but it goes only once its source's
    /// removal deadline has passed too: `removalDays[source]` days after `expiresAt`. A source with no removal
    /// deadline in `removalDays` has its entries dropped when they expire. Between the two deadlines a product is
    /// expired but kept, which is what Suggest…'s Show expired reveals (decision 957). Rewrites `products.json` once,
    /// and only when something went. A product another source still lists stays, with its photo and judgment.
    public func purgeExpired(
        now: Date, removalDays: [String: Int] = [:]
    ) throws(SuggestionStoreError) -> SourcePurgeSummary {
        try purge { entry in
            guard entry.isExpired(at: now), let expiresAt = entry.expiresAt else { return false }
            guard let days = removalDays[entry.source] else { return true }
            return now >= expiresAt.addingTimeInterval(Double(days) * 86_400)
        }
    }

    /// Removes a source: all its entries, then, as `purgeExpired` does, the products left bare with their photos and
    /// judgments, and every catalog file of the source (decision 913).
    public func removeSource(_ id: String) throws(SuggestionStoreError) -> SourcePurgeSummary {
        var summary = try purge(deletingCatalogFiles: false) { $0.source == id }
        summary.filesDeleted += try deleteCatalogFiles(of: id)
        return summary
    }

    /// Rewrites `judgments.jsonl` without the lines of `productIDs`, every other line byte for byte; returns how many
    /// lines went. Through a temporary file and a rename.
    public func removeJudgments(of productIDs: Set<String>) throws(SuggestionStoreError) -> Int {
        guard !productIDs.isEmpty, FileManager.default.fileExists(atPath: judgmentsFile.path) else { return 0 }
        struct Line: Decodable { var productID: String }
        let data: Data
        do { data = try Data(contentsOf: judgmentsFile) } catch {
            throw .unreadable(path: judgmentsFile.path, reason: error.localizedDescription)
        }
        var kept = Data()
        var removed = 0
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        // A last line without its newline was cut short by a crash; appending drops it too.
        if data.last != 0x0A, !lines.isEmpty { lines.removeLast() }
        for line in lines {
            if let id = (try? JSONDecoder().decode(Line.self, from: Data(line)))?.productID, productIDs.contains(id) {
                removed += 1
                continue
            }
            kept.append(contentsOf: line)
            kept.append(0x0A)
        }
        guard removed > 0 else { return 0 }
        do { try kept.write(to: judgmentsFile, options: .atomic) } catch {
            throw .unwritable(path: judgmentsFile.path, reason: error.localizedDescription)
        }
        return removed
    }

    // MARK: Internals

    private func purge(
        deletingCatalogFiles: Bool = true, dropping drop: (ProductSourceRef) -> Bool
    ) throws(SuggestionStoreError) -> SourcePurgeSummary {
        guard hasIndex else { return SourcePurgeSummary() }
        var summary = SourcePurgeSummary()
        var kept: [SuggestionProduct] = []
        var droppedIDs: Set<String> = []
        // Per source, its entries before and how many of them go.
        var entries: [String: Int] = [:]
        var dropped: [String: Int] = [:]
        for var product in try products() {
            for entry in product.sources {
                entries[entry.source, default: 0] += 1
                if drop(entry) { dropped[entry.source, default: 0] += 1 }
            }
            let before = product.sources.count
            product.sources.removeAll(where: drop)
            summary.sourceEntriesDropped += before - product.sources.count
            if product.sources.isEmpty {
                summary.productsDropped += 1
                droppedIDs.insert(product.id)
            } else {
                kept.append(product)
            }
        }
        guard summary.sourceEntriesDropped > 0 else { return summary }
        try write(products: kept)
        summary.judgmentsDeleted = try removeJudgments(of: droppedIDs)
        summary.photosDeleted = deletePhotos(of: droppedIDs)
        if deletingCatalogFiles {
            for (id, count) in dropped where entries[id] == count {
                summary.filesDeleted += try deleteCatalogFiles(of: id)
            }
        }
        return summary
    }

    /// Deletes every `.catalog.jsonl` in `sources/<id>/`; the folder and any feed file the owner put there stay.
    private func deleteCatalogFiles(of source: String) throws(SuggestionStoreError) -> Int {
        let folder = sourceFolder(source)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var deleted = 0
        for name in names where name.hasSuffix(PluginSource.fileSuffix) {
            let file = folder.appending(path: name)
            do { try FileManager.default.removeItem(at: file) } catch {
                throw .unwritable(path: file.path, reason: error.localizedDescription)
            }
            deleted += 1
        }
        return deleted
    }

    /// Deletes `photos/<id>.*` and any file named for a product ID in a pass's folder.
    private func deletePhotos(of productIDs: Set<String>) -> Int {
        let fileManager = FileManager.default
        var folders = [photos]
        folders += ((try? fileManager.contentsOfDirectory(atPath: passes.path)) ?? []).map {
            passes.appending(path: $0, directoryHint: .isDirectory)
        }
        var deleted = 0
        for folder in folders {
            for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] {
                guard productIDs.contains((name as NSString).deletingPathExtension) else { continue }
                if (try? fileManager.removeItem(at: folder.appending(path: name))) != nil { deleted += 1 }
            }
        }
        return deleted
    }
}
