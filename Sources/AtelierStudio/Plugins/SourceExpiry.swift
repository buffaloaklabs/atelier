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

extension ProductSourceRef {
    /// Whether this entry is past its grace at `now`: `graceDays` after its `expiresAt` (decision 957), the point at which
    /// the purge removes it and Show expired no longer offers it. Never for an entry with no `expiresAt`.
    public func isPastGrace(at now: Date, graceDays: Int) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt.addingTimeInterval(Double(graceDays) * 86_400)
    }

    /// This entry's `expiresAt` under a refresh limit of `refreshDays` (decision 1030): `fetchedAt` plus `refreshDays`
    /// when that is earlier than its own, or when it had none, and its own otherwise, so a longer limit never extends
    /// it. An entry read before stamps existed has no `fetchedAt` and keeps what it has.
    public func expiry(underRefreshDays refreshDays: Int) -> Date? {
        guard let fetchedAt else { return expiresAt }
        let limit = fetchedAt.addingTimeInterval(Double(refreshDays) * 86_400)
        guard let expiresAt else { return limit }
        return min(expiresAt, limit)
    }
}

/// Where the index's products are filtered for the studio and the CLI (decisions 874 and 913).
public enum SuggestionSources {
    /// The products with at least one source entry that has not expired at `now`, without the entries that have
    /// (decision 1586); with `includeExpired`, those whose every entry has expired too, as they are.
    /// The CLI's filter: it applies no terms, since the CLI lists what the studio may not show (decision 874).
    public static func unexpired(
        _ products: [SuggestionProduct], now: Date, includeExpired: Bool = false
    ) -> [SuggestionProduct] {
        reduced(products) { entry in entry.isExpired(at: now) ? (includeExpired ? .expired : .hidden) : .current }
    }

    /// How a list takes a source entry.
    private enum Standing {
        case current
        /// Shown only for a product with no current entry.
        case expired
        case hidden
    }

    /// Each product with only the entries a list may show, and the products left with none dropped (decision 1586): a
    /// hidden entry's size, price, page and name go with it (`SuggestionProduct.removeSources`), so matching never
    /// chooses them. An expired entry stands only when no entry is current, since a product with a current one never
    /// reads as expired (decision 952).
    private static func reduced(
        _ products: [SuggestionProduct], standing: (ProductSourceRef) -> Standing
    ) -> [SuggestionProduct] {
        products.compactMap { product in
            let standings = product.sources.map(standing)
            let wanted: Standing = standings.contains(.current) ? .current : .expired
            guard standings.contains(wanted) else { return nil }
            // Asked even when every entry stays: an index an earlier version purged may hold sizes with no entry.
            var product = product
            product.removeSources { standing($0) != wanted }
            return product
        }
    }

    /// The products the studio may show: with an entry that is current, or with `includeExpired` expired but within its
    /// grace (decision 957), whose source is in `registry` and whose terms the studio may show, which is to say shown in
    /// the app (decisions 913 and 951); an attribution the terms require is displayed with the product. Each comes
    /// without the entries the studio may not show, and without its expired ones when another is current (decision
    /// 1586).
    public static func showable(
        _ products: [SuggestionProduct], registry: SourceRegistry, now: Date, includeExpired: Bool = false
    ) -> [SuggestionProduct] {
        reduced(products) { entry in
            guard isShown(entry, registry: registry, now: now, includeExpired: includeExpired) else { return .hidden }
            return entry.isExpired(at: now) ? .expired : .current
        }
    }

    /// Whether the studio shows `entry` at `now`: its source may be shown, and it is current, or expired and, with
    /// `includeExpired`, still within its source's grace.
    public static func isShown(
        _ entry: ProductSourceRef, registry: SourceRegistry, now: Date, includeExpired: Bool
    ) -> Bool {
        guard registry.source(id: entry.source)?.terms.showableInStudio == true else { return false }
        if !entry.isExpired(at: now) { return true }
        return includeExpired && !entry.isPastGrace(at: now, graceDays: registry.graceDays(of: entry.source))
    }
}

/// What a purge or a removal deleted (decision 913).
public struct SourcePurgeSummary: Sendable, Equatable {
    public var productsDropped: Int
    public var sourceEntriesDropped: Int
    public var filesDeleted: Int
    public var photosDeleted: Int
    public var judgmentsDeleted: Int
    /// Sizes read from pages for the entries dropped (decision 985).
    public var pageSizesDeleted: Int
    /// Why `page-sizes.json` could not be pruned, and what was done with it: a removal deletes it, a purge leaves it
    /// (decision 989); `nil` when nothing went wrong.
    public var pageSizesProblem: String?

    public init(
        productsDropped: Int = 0, sourceEntriesDropped: Int = 0, filesDeleted: Int = 0, photosDeleted: Int = 0,
        judgmentsDeleted: Int = 0, pageSizesDeleted: Int = 0, pageSizesProblem: String? = nil
    ) {
        self.pageSizesDeleted = pageSizesDeleted
        self.pageSizesProblem = pageSizesProblem
        self.productsDropped = productsDropped
        self.sourceEntriesDropped = sourceEntriesDropped
        self.filesDeleted = filesDeleted
        self.photosDeleted = photosDeleted
        self.judgmentsDeleted = judgmentsDeleted
    }

    /// Whether nothing was deleted.
    public var isEmpty: Bool { self == SourcePurgeSummary() }

    /// What a removal deleted: "3 products, 2 photos, 3 judgments and 1 catalog files deleted", naming the sizes read
    /// from pages before the catalog files when any went (decision 985).
    public var removalWords: String {
        "\(productsDropped) products, \(photosDeleted) photos, \(judgmentsDeleted) judgments"
            + (pageSizesDeleted > 0 ? ", \(pageSizesDeleted) sizes read from pages" : "")
            + " and \(filesDeleted) catalog files deleted"
            + (pageSizesProblem.map { ". \($0)" } ?? "")
    }

    /// What a purge dropped: "Dropped 1 expired products (2 source entries, 1 photos, 1 judgments, 1 catalog files)."
    /// with the sizes read from pages when any went (decision 985).
    public var purgeWords: String {
        "Dropped \(productsDropped) expired products (\(sourceEntriesDropped) source entries, "
            + "\(photosDeleted) photos, \(judgmentsDeleted) judgments, "
            + (pageSizesDeleted > 0 ? "\(pageSizesDeleted) sizes read from pages, " : "")
            + "\(filesDeleted) catalog files)."
            + (pageSizesProblem.map { " \($0)." } ?? "")
    }
}

extension SuggestionStore {
    /// Drops every source entry that is past its grace at `now`, with the size read from its page, and each product
    /// left with none, with its photos and judgment lines; deletes a source's catalog files when every one of its entries went. An entry has expired at its
    /// `expiresAt` (`ProductSourceRef.isExpired(at:)`) and goes `graceDays(source)` days later: between the two a product
    /// is expired but kept, which is what Suggest…'s Show expired reveals (decision 957). Rewrites `products.json` once,
    /// under the index's lock, and only when something went. A product another source still lists stays, with its
    /// photo and judgment.
    public func purgeExpired(
        now: Date,
        graceDays: (String) -> Int = { _ in Int(SuggestionConstants.expiredGraceDays.value) }
    ) throws(SuggestionStoreError) -> SourcePurgeSummary {
        try purge { $0.isPastGrace(at: now, graceDays: graceDays($0.source)) }
    }

    /// `purgeExpired(now:graceDays:)` with each source's grace from `registry`.
    public func purgeExpired(now: Date, registry: SourceRegistry) throws(SuggestionStoreError) -> SourcePurgeSummary {
        try purgeExpired(now: now, graceDays: registry.graceDays(of:))
    }

    /// Removes a source: all its entries and every size read from its pages, then, as `purgeExpired` does, the products
    /// left bare with their photos and judgments, and every catalog file of the source (decisions 913 and 985).
    public func removeSource(_ id: String) throws(SuggestionStoreError) -> SourcePurgeSummary {
        var summary = try purge(deletingCatalogFiles: false, removal: true) { $0.source == id }
        summary.filesDeleted += try deleteCatalogFiles(of: id)
        return summary
    }

    /// The products whose photos `deletePhotos(ofSource:registry:)` deletes: every product that lists `id`, apart from
    /// one another of whose sources `registry` lets keep photos (decision 994).
    public func photoOwners(ofSource id: String, registry: SourceRegistry) throws(SuggestionStoreError) -> Set<String> {
        guard hasIndex else { return [] }
        return Set(
            try products().filter { product in
                product.sources.contains { $0.source == id }
                    && !product.sources.contains {
                        $0.source != id && (registry.source(id: $0.source)?.terms.mayKeepPhotos ?? false)
                    }
            }.map(\.id))
    }

    /// Deletes the photos of `photoOwners(ofSource:registry:)`, and returns how many files went: what a source whose
    /// terms no longer let photos be kept asks (decisions 991 and 994). A photo is only for judging, so a product judged
    /// again downloads it again.
    public func deletePhotos(ofSource id: String, registry: SourceRegistry) throws(SuggestionStoreError) -> Int {
        deletePhotos(of: try photoOwners(ofSource: id, registry: registry))
    }

    /// The photo files `ids` have, counted and not deleted.
    public func photoFiles(of ids: Set<String>) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: photos.path)) ?? []).filter {
            ids.contains(($0 as NSString).deletingPathExtension)
        }.count
    }

    /// Moves each of `id`'s entries' `expiresAt` to its expiry under `refreshDays`
    /// (`ProductSourceRef.expiry(underRefreshDays:)`), so a shorter refresh limit reaches what is already indexed and a
    /// longer one changes nothing (decision 1030).
    /// Rewrites `products.json` once, under the index's lock, and only when an entry moved; returns how many moved.
    public func shortenExpiry(source id: String, refreshDays: Int) throws(SuggestionStoreError) -> Int {
        guard hasIndex else { return 0 }
        return try locked { () throws(SuggestionStoreError) -> Int in
            var moved = 0
            var products = try products()
            for index in products.indices {
                for entry in products[index].sources.indices where products[index].sources[entry].source == id {
                    let current = products[index].sources[entry]
                    let earlier = current.expiry(underRefreshDays: refreshDays)
                    guard earlier != current.expiresAt else { continue }
                    products[index].sources[entry].expiresAt = earlier
                    moved += 1
                }
            }
            if moved > 0 { try write(products: products) }
            return moved
        }
    }

    /// `purgeExpired(now:graceDays:)` for one source's entries only.
    public func purgeExpired(source id: String, now: Date, graceDays: Int) throws(SuggestionStoreError)
        -> SourcePurgeSummary
    {
        try purge { $0.source == id && $0.isPastGrace(at: now, graceDays: graceDays) }
    }

    /// Rewrites `judgments.jsonl` without the lines of `productIDs`, every other line byte for byte; returns how many
    /// lines went. Through a temporary file and a rename, holding the file's own lock, so an append waiting for it
    /// writes to the new file (decision 1350).
    public func removeJudgments(of productIDs: Set<String>) throws(SuggestionStoreError) -> Int {
        guard !productIDs.isEmpty else { return 0 }
        let file = judgmentsFile
        let removed = try JSONLines.withFileLock(file, create: false) { _ throws(SuggestionStoreError) -> Int in
            struct Line: Decodable { var productID: String }
            let data: Data
            do { data = try Data(contentsOf: file) } catch {
                throw .unreadable(path: file.path, reason: error.localizedDescription)
            }
            var kept = Data()
            var removed = 0
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            // A last line without its newline was cut short by a crash; appending drops it too.
            if data.last != 0x0A, !lines.isEmpty { lines.removeLast() }
            for line in lines {
                if let id = (try? JSONDecoder().decode(Line.self, from: Data(line)))?.productID,
                    productIDs.contains(id)
                {
                    removed += 1
                    continue
                }
                kept.append(contentsOf: line)
                kept.append(0x0A)
            }
            guard removed > 0 else { return 0 }
            do { try kept.write(to: file, options: .atomic) } catch {
                throw .unwritable(path: file.path, reason: error.localizedDescription)
            }
            return removed
        }
        return removed ?? 0
    }

    // MARK: Internals

    private func purge(
        deletingCatalogFiles: Bool = true, removal: Bool = false, dropping drop: (ProductSourceRef) -> Bool
    ) throws(SuggestionStoreError) -> SourcePurgeSummary {
        try locked { () throws(SuggestionStoreError) -> SourcePurgeSummary in
            var droppedKeys: Set<PageSizeKey> = []
            var summary = try purgeProductsLocked(
                deletingCatalogFiles: deletingCatalogFiles, droppedKeys: &droppedKeys, dropping: drop)
            // Page sizes last, so a page-size file that cannot be read never keeps the products, photos, judgments
            // or catalog files the terms say must go (decision 989). A page size goes with its entry, and a removed
            // source's go even when no product lists them or no index is written (decision 985).
            if removal || !droppedKeys.isEmpty {
                prunePageSizesLocked(into: &summary, removal: removal) { record in
                    droppedKeys.contains(record.key)
                        || drop(ProductSourceRef(source: record.source, itemID: record.itemID))
                }
            }
            return summary
        }
    }

    /// Drops the page sizes `drop` names. When the file cannot be read or written, a removal deletes it, since removing
    /// a source deletes everything it owns, and a purge leaves it; either way the summary says so.
    private func prunePageSizesLocked(
        into summary: inout SourcePurgeSummary, removal: Bool, dropping drop: (PageSizeRecord) -> Bool
    ) {
        do {
            summary.pageSizesDeleted = try removePageSizesLocked(where: drop)
        } catch {
            guard removal else {
                summary.pageSizesProblem = "\(error.description) It was left as it is"
                return
            }
            do {
                try FileManager.default.removeItem(at: pageSizesFile)
                summary.pageSizesProblem = "\(error.description) It was deleted, with every size read from a page"
            } catch let deletion {
                summary.pageSizesProblem =
                    "\(error.description) It could not be deleted either: \(deletion.localizedDescription)"
            }
        }
    }

    private func purgeProductsLocked(
        deletingCatalogFiles: Bool, droppedKeys: inout Set<PageSizeKey>, dropping drop: (ProductSourceRef) -> Bool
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
                if drop(entry) {
                    dropped[entry.source, default: 0] += 1
                    droppedKeys.insert(PageSizeKey(entry))
                }
            }
            let before = product.sources.count
            product.removeSources(where: drop)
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

    /// Deletes every `.catalog.jsonl` in `sources/<id>/`; the folder and any feed file the owner put there stay. A
    /// program's pass under way goes first: its products so far are in those files, so a run that went on from its
    /// cursor would end the pass with the rest alone and call that the whole catalog (decision 1589).
    private func deleteCatalogFiles(of source: String) throws(SuggestionStoreError) -> Int {
        let folder = sourceFolder(source)
        ProgramPassState.clear(in: folder)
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
