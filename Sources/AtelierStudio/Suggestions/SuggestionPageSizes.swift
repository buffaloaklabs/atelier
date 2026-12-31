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
    /// Every size the page offers when it offers more than one (decision 1143): its `ProductGroup`'s variants and the
    /// plan sizes it lists. `width`, `depth` and `height` are still the size the page is read as, the chosen one, else
    /// the first offered. `nil` for a page of one size, and in a record read before it.
    public var options: [PageSizeOption]?

    public init(
        source: String, itemID: String, productID: String, width: Double, depth: Double, height: Double?,
        pageURL: String, readAt: Date, options: [PageSizeOption]? = nil
    ) {
        self.options = options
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

/// One size a product's page offers (decision 1143): its width and depth in meters, as the page gives them or, for a
/// rug's plan size, the longer length as the width; its height when given; the words it was read from; and the price
/// and page address of that size when the page's variant gives them.
public struct PageSizeOption: Codable, Sendable, Equatable {
    public var width: Double
    public var depth: Double
    public var height: Double?
    /// The variant's name or the listed line, as written.
    public var label: String?
    public var price: Money?
    /// The variant's own page, when the page names one; else the page read.
    public var pageURL: String?
    /// A round rug's size.
    public var isRound: Bool?

    public init(
        width: Double, depth: Double, height: Double? = nil, label: String? = nil, price: Money? = nil,
        pageURL: String? = nil, isRound: Bool? = nil
    ) {
        self.width = width
        self.depth = depth
        self.height = height
        self.label = label
        self.price = price
        self.pageURL = pageURL
        self.isRound = isRound
    }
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

/// `page-sizes.json`: every size read from a page, rewritten whole under the index's lock. Version 2 adds a record's
/// `options` (decision 1143); version 1 is still read.
public struct PageSizesFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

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

    /// `product` with its page size in place when its own is not matchable or lacks a width or a depth, and the record applied; `product` as it is
    /// and `nil` when its own size stands, no page was read, or the product's page is no longer the one read
    /// (decision 989).
    /// A product sold in several sizes the index already knows keeps them too. A record that keeps several sizes gives
    /// the product one variant for each, which matching chooses among (decision 1143).
    public func applied(to product: SuggestionProduct) -> (product: SuggestionProduct, record: PageSizeRecord?) {
        guard product.sizeVariants.isEmpty else { return (product, nil) }
        let own = product.size.flatMap { $0.isMatchable(as: product.kind) ? $0 : nil }
        if let own, own.width != nil, own.depth != nil { return (product, nil) }
        guard let record = record(for: product), record.pageURL == product.pageURL else { return (product, nil) }
        let read = SuggestionPageSizeReading.size(of: record, kind: product.kind)
        // A size that lacks a width or a depth gives way to a fuller one its page gave (decision 2146).
        if own != nil, !read.isMatchable(as: product.kind) { return (product, nil) }
        var sized = product
        sized.size = read
        if let options = record.options, options.count > 1, let entry = product.sources.first {
            let seen = record.readAt
            sized.variants = options.map { option in
                ProductVariant(
                    entry: entry, name: option.label ?? product.name,
                    size: SuggestionPageSizeReading.size(of: option, kind: product.kind),
                    price: option.price.map {
                        PriceSighting(price: $0, seenAt: seen, pageURL: option.pageURL ?? record.pageURL)
                    }
                        ?? product.latestPrice,
                    pageURL: option.pageURL ?? product.pageURL,
                    affiliateURL: option.pageURL == nil ? product.affiliateURL : nil)
            }
        }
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

    /// A record from a whole listing (decision 1143): the size the page is read as, as `record(from:footprint:…)` reads
    /// it, and every size the page offers: its `ProductGroup` variants' lettered sizes for any kind, and for a rug the
    /// plan sizes in its variants' names and the plan sizes it lists, the longer length as the width. A page that
    /// offers several sizes and chooses none is read as the first it offers, the others kept as options, which matching
    /// chooses among. `nil` when the page gives no size at all.
    public static func record(
        from listing: ProductListing, product: SuggestionProduct, readAt: Date
    ) -> PageSizeRecord? {
        var options: [PageSizeOption] = []
        func add(_ option: PageSizeOption) {
            guard option.width > 0, option.depth > 0 else { return }
            if let index = options.firstIndex(where: { isSame($0, option) }) {
                options[index].price = options[index].price ?? option.price
                options[index].pageURL = options[index].pageURL ?? option.pageURL
                options[index].label = options[index].label ?? option.label
            } else {
                options.append(option)
            }
        }
        let rug = product.kind == .rug
        for variant in listing.variantSizes ?? [] {
            if let width = variant.width, let depth = variant.depth {
                add(
                    PageSizeOption(
                        width: width, depth: depth, height: variant.height.flatMap { $0 > 0 ? $0 : nil },
                        label: variant.name, price: variant.price, pageURL: variant.url))
            } else if rug, let plan = variant.plan {
                add(
                    PageSizeOption(
                        width: plan.longer, depth: plan.shorter, label: variant.name, price: variant.price,
                        pageURL: variant.url, isRound: variant.isRound))
            }
        }
        if rug {
            for footprint in listing.footprints ?? [] {
                add(
                    PageSizeOption(
                        width: footprint.longer, depth: footprint.shorter, label: footprint.quote,
                        isRound: footprint.isRound))
            }
        }
        // A variant's own page on another host than the page read is not taken: the page read is opened instead.
        let host = URL(string: product.pageURL)?.host()?.lowercased()
        for index in options.indices {
            guard let page = options[index].pageURL else { continue }
            if URL(string: page)?.host()?.lowercased() != host || !Piece.isWebAddress(page) {
                options[index].pageURL = nil
            }
        }
        var record = record(
            from: listing.dimensions, footprint: listing.footprint, product: product, readAt: readAt)
        var isRound = listing.footprint?.isRound
        if record == nil, let first = options.first, let ref = product.sources.first {
            record = PageSizeRecord(
                source: ref.source, itemID: ref.itemID, productID: product.id, width: first.width, depth: first.depth,
                height: first.height, pageURL: product.pageURL, readAt: readAt)
            isRound = first.isRound
        }
        guard var found = record else { return nil }
        // One round size is kept too, since only an option says that a size is round (decision 2025).
        if options.count > 1 || options.first?.isRound == true {
            // The size the page is read as is one of its options.
            let round = options.contains {
                $0.isRound == true
                    && isSame(
                        $0, PageSizeOption(width: found.width, depth: found.depth, isRound: true))
            }
            let primary = PageSizeOption(
                width: found.width, depth: found.depth, height: found.height,
                isRound: round && isRound == true ? true : nil)
            if !options.contains(where: { isSame($0, primary) }) { options.insert(primary, at: 0) }
            found.options = options
        }
        return found
    }

    private static func isSame(_ a: PageSizeOption, _ b: PageSizeOption) -> Bool {
        let straight = abs(a.width - b.width) < 0.001 && abs(a.depth - b.depth) < 0.001
        let across = abs(a.width - b.depth) < 0.001 && abs(a.depth - b.width) < 0.001
        return (straight || across) && (a.isRound == true) == (b.isRound == true)
    }

    /// Whether any size `record` gives would be listed for `item` (decision 1143).
    public static func isListed(_ record: PageSizeRecord, kind: FurnitureKind?, item: PlacedItem) -> Bool {
        let sizes = [size(of: record, kind: kind)] + (record.options ?? []).map { size(of: $0, kind: kind) }
        return sizes.contains { SuggestionMatcher.isWithinTolerance($0, item: item) }
    }

    /// The size a record gives, held out as the index's own sizes are when an axis lies far outside the kind's range.
    public static func size(of record: PageSizeRecord, kind: FurnitureKind?) -> ProductSize {
        let round = record.options?.first {
            abs($0.width - record.width) < 0.001 && abs($0.depth - record.depth) < 0.001
        }?
        .isRound
        var size = ProductSize(
            width: record.width, depth: record.depth, height: record.height, readFrom: .page, isRound: round)
        size.heldOut = SuggestionNormalizer.isHeldOut(size, kind: kind)
        return size
    }

    /// The size one of a page's options gives, held out likewise.
    public static func size(of option: PageSizeOption, kind: FurnitureKind?) -> ProductSize {
        var size = ProductSize(
            width: option.width, depth: option.depth, height: option.height, readFrom: .page, isRound: option.isRound)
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

    func writePageSizes(_ sizes: [PageSizeRecord]) throws(SuggestionStoreError) {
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
