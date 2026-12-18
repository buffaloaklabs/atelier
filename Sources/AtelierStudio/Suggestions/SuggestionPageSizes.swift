import AtelierCore
import Foundation

/// A product's size read from its page when the owner asked (Read Size from Page, decisions 981 and 983): Core's
/// reading of the page, keyed by the source and the source's item ID, with where and when it was read. Kept in
/// `suggestions/page-sizes.json`, never in `products.json` or a `.catalog.jsonl` file.
public struct PageSizeRecord: Codable, Sendable, Equatable {
    public var source: String
    public var itemID: String
    /// The product's ID when it was read, for a person reading the file; the key is `source` and `itemID`.
    public var productID: String
    /// Meters.
    public var width: Double
    public var depth: Double
    public var height: Double?
    /// The page read: the product's `pageURL`, never its affiliate link.
    public var pageURL: String
    public var readAt: Date

    public init(
        source: String, itemID: String, productID: String, width: Double, depth: Double, height: Double?,
        pageURL: String, readAt: Date
    ) {
        self.source = source
        self.itemID = itemID
        self.productID = productID
        self.width = width
        self.depth = depth
        self.height = height
        self.pageURL = pageURL
        self.readAt = readAt
    }

    /// The key a record is found by: its source and item ID.
    public var key: PageSizeKey { PageSizeKey(source: source, itemID: itemID) }
}

/// A source and its item ID, which a page size is kept under.
public struct PageSizeKey: Sendable, Hashable {
    public var source: String
    public var itemID: String

    public init(source: String, itemID: String) {
        self.source = source
        self.itemID = itemID
    }

    public init(_ ref: ProductSourceRef) {
        self.init(source: ref.source, itemID: ref.itemID)
    }
}

/// `page-sizes.json`: every size read from a page, rewritten whole under the index's lock.
public struct PageSizesFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var sizes: [PageSizeRecord]

    public init(sizes: [PageSizeRecord]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.sizes = sizes
    }
}

/// The sizes read from pages, applied to the index's products (decision 984): a record stands for a product only while
/// the product's own size is unknown or held out, so a later snapshot that brings dimensions wins.
public struct SuggestionPageSizes: Sendable {
    private let records: [PageSizeKey: PageSizeRecord]

    public init(_ records: [PageSizeRecord] = []) {
        var byKey: [PageSizeKey: PageSizeRecord] = [:]
        for record in records { byKey[record.key] = record }
        self.records = byKey
    }

    public static let none = SuggestionPageSizes()

    public var isEmpty: Bool { records.isEmpty }

    /// The record of any of `product`'s source entries, the first entry's first.
    public func record(for product: SuggestionProduct) -> PageSizeRecord? {
        for ref in product.sources {
            if let record = records[PageSizeKey(ref)] { return record }
        }
        return nil
    }

    /// `product` with its page size in place when its own is not matchable, and the record applied; `product` as it is
    /// and `nil` when its own size stands, no page was read, or the product's page is no longer the one read
    /// (decision 989).
    public func applied(to product: SuggestionProduct) -> (product: SuggestionProduct, record: PageSizeRecord?) {
        if product.size?.isMatchable == true { return (product, nil) }
        guard let record = record(for: product), record.pageURL == product.pageURL else { return (product, nil) }
        var sized = product
        sized.size = SuggestionPageSizeReading.size(of: record, kind: product.kind)
        return (sized, record)
    }
}

/// Core's reading of a product page turned into a page size (decision 981): the width and depth the page states, and
/// its height when it states one; no model reads or measures.
public enum SuggestionPageSizeReading {
    /// A record from the page's dimensions; `nil` when the page gives no width or no depth. A rug whose page gives no
    /// lettered width and depth takes the plan size the page lists without letters (`footprint`), the longer length as
    /// its width, since a rug is matched either way round; a mat's thickness on that line is not read, so it has no
    /// height (decision 1091).
    public static func record(
        from dimensions: StructuredDimensions, footprint: ListedFootprint? = nil, product: SuggestionProduct,
        readAt: Date
    ) -> PageSizeRecord? {
        guard let ref = product.sources.first else { return nil }
        var width = dimensions.width?.value
        var depth = dimensions.depth?.value
        var height = dimensions.height.map(\.value).flatMap { $0 > 0 ? $0 : nil }
        if width == nil || depth == nil, product.kind == .rug, let footprint {
            width = footprint.longer
            depth = footprint.shorter
            height = nil
        }
        guard let width, let depth, width > 0, depth > 0 else { return nil }
        return PageSizeRecord(
            source: ref.source, itemID: ref.itemID, productID: product.id, width: width, depth: depth,
            height: height, pageURL: product.pageURL, readAt: readAt)
    }

    /// The size a record gives, held out as the index's own sizes are when an axis lies far outside the kind's range.
    public static func size(of record: PageSizeRecord, kind: FurnitureKind?) -> ProductSize {
        var size = ProductSize(width: record.width, depth: record.depth, height: record.height, readFrom: .page)
        size.heldOut = SuggestionNormalizer.isHeldOut(size, kind: kind)
        return size
    }
}

extension SuggestionStore {
    public var pageSizesFile: URL { root.appending(path: "page-sizes.json") }

    /// Every size read from a page; none before the first.
    public func pageSizes() throws(SuggestionStoreError) -> [PageSizeRecord] {
        guard FileManager.default.fileExists(atPath: pageSizesFile.path) else { return [] }
        do {
            let data = try Data(contentsOf: pageSizesFile)
            let version = try JSONDecoder().decode(PageSizesVersion.self, from: data).schemaVersion
            if version > PageSizesFile.currentSchemaVersion {
                throw SuggestionStoreError.newerVersion(path: pageSizesFile.path, version: version)
            }
            return try ContractCoding.decoder.decode(PageSizesFile.self, from: data).sizes
        } catch let error as SuggestionStoreError {
            throw error
        } catch {
            throw .unreadable(path: pageSizesFile.path, reason: error.localizedDescription)
        }
    }

    /// The sizes read from pages for matching, and why none could be read: an unreadable or newer `page-sizes.json`
    /// is a cache of reads that can be redone, so it never breaks a list; the sizes are ignored and the problem is
    /// said once (decision 989).
    public func pageSizesForMatching() -> (sizes: SuggestionPageSizes, problem: String?) {
        do throws(SuggestionStoreError) {
            return (SuggestionPageSizes(try pageSizes()), nil)
        } catch {
            return (.none, SuggestionText.pageSizesIgnored(error))
        }
    }

    /// Keeps `record`, in place of any earlier one of the same source and item, under the index's lock, while some
    /// product still lists its source and item; returns `false` and writes nothing when none does, as after the
    /// source was removed or the entry dropped during the read (decision 987).
    @discardableResult
    public func recordPageSize(_ record: PageSizeRecord) throws(SuggestionStoreError) -> Bool {
        try locked { () throws(SuggestionStoreError) -> Bool in
            guard try products().contains(where: { $0.sources.contains { PageSizeKey($0) == record.key } }) else {
                return false
            }
            var sizes = try pageSizes().filter { $0.key != record.key }
            sizes.append(record)
            try writePageSizes(sizes)
            return true
        }
    }

    /// Drops the records `drop` names and returns how many went. The caller holds the lock.
    func removePageSizesLocked(where drop: (PageSizeRecord) -> Bool) throws(SuggestionStoreError) -> Int {
        let sizes = try pageSizes()
        let kept = sizes.filter { !drop($0) }
        guard kept.count < sizes.count else { return 0 }
        try writePageSizes(kept)
        return sizes.count - kept.count
    }

    private func writePageSizes(_ sizes: [PageSizeRecord]) throws(SuggestionStoreError) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let ordered = sizes.sorted { ($0.source, $0.itemID) < ($1.source, $1.itemID) }
            let data = try ContractCoding.encoder.encode(PageSizesFile(sizes: ordered))
            try (data + Data("\n".utf8)).write(to: pageSizesFile, options: .atomic)
        } catch {
            throw .unwritable(path: pageSizesFile.path, reason: error.localizedDescription)
        }
    }

    private struct PageSizesVersion: Decodable {
        var schemaVersion: Int
    }
}
