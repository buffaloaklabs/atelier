import AtelierCore
import Foundation

/// Feed records into the index's products (the suggestions design, 5.2; decision 868): the kind from the source's
/// category table, the size read by Core, identity by a strong identifier, stable IDs and price sightings.
public enum SuggestionNormalizer {
    /// How far outside its kind's `typicalSize` a size may be before it is held out of size matching: more than 50%
    /// below the range's low end or above its high end (changeable).
    public static let heldOutFactor = 0.5

    /// `<source>-<first 10 hex of the SHA-256 of itemID>`.
    public static func productID(source: String, itemID: String) -> String {
        "\(source)-\(SHA256Digest.hex(of: Data(itemID.utf8)).prefix(10))"
    }

    /// The size a record gives: the fields when they give a width or depth, else the description's lettered phrases;
    /// nil when neither does. Held out when some axis is far outside `kind`'s typical size.
    public static func size(of record: FeedRecord, kind: FurnitureKind?) -> ProductSize? {
        let fields = record.dimensionFields
        let width = fields.width.flatMap(ProductDimensions.length)
        let depth = fields.depth.flatMap(ProductDimensions.length)
        let height = fields.height.flatMap(ProductDimensions.length)
        var size: ProductSize?
        if width != nil || depth != nil {
            size = ProductSize(width: width, depth: depth, height: height, readFrom: .fields)
        } else {
            let text = ProductDimensions.described(record.description)
            if text.width != nil || text.depth != nil {
                size = ProductSize(width: text.width, depth: text.depth, height: text.height, readFrom: .text)
            }
        }
        if var found = size {
            found.heldOut = isHeldOut(found, kind: kind)
            size = found
        }
        return size
    }

    /// Whether a known axis of `size` lies more than `heldOutFactor` outside `kind`'s typical range.
    public static func isHeldOut(_ size: ProductSize, kind: FurnitureKind?) -> Bool {
        guard let kind else { return false }
        let typical = kind.typicalSize
        func outside(_ value: Double?, _ range: ClosedRange<Double>) -> Bool {
            guard let value else { return false }
            return value < range.lowerBound * (1 - heldOutFactor) || value > range.upperBound * (1 + heldOutFactor)
        }
        return outside(size.width, typical.width) || outside(size.depth, typical.depth)
            || outside(size.height, typical.height)
    }

    /// `existing` with `records`, the latest file of `source`, read in: each record updates its product or makes one;
    /// a record sharing a strong identifier with another source's product joins it, under that product's ID, its own
    /// ID kept as an alias; a product `source` no longer lists loses that source, and is dropped when it has no other.
    /// A price sighting dated `seenAt` is added when the price changed. With `complete` false (a limited, canceled or
    /// failed pass) nothing is dropped: the records upsert and every other entry stays (decision 911). With a `stamp`,
    /// each record's source entry takes its fetch time, expiry and terms version.
    public static func normalize(
        _ records: [FeedRecord], source: String, into existing: [SuggestionProduct], seenAt: Date,
        complete: Bool = true, stamp: SourceStamp? = nil
    ) -> [SuggestionProduct] {
        let listed = Set(records.map(\.itemID))
        var products = existing.compactMap { product -> SuggestionProduct? in
            guard complete else { return product }
            var product = product
            product.removeSources { $0.source == source && !listed.contains($0.itemID) }
            return product.sources.isEmpty ? nil : product
        }
        for record in records {
            let ref = ProductSourceRef(source: source, itemID: record.itemID)
            let id = productID(source: source, itemID: record.itemID)
            let index =
                products.firstIndex { $0.sources.contains(ref) }
                ?? products.firstIndex { $0.id == id || $0.aliases.contains(id) }
                ?? products.firstIndex { ProductIdentifier.sameProduct($0.identifiers, record.identifiers) }
            guard let index else {
                var made = newProduct(record, id: id, seenAt: seenAt)
                applying(stamp, to: &made, ref: ref)
                products.append(made)
                continue
            }
            var product = products[index]
            if !product.sources.contains(ref) { product.sources.append(ref) }
            if product.id != id, !product.aliases.contains(id) { product.aliases.append(id) }
            for identifier in record.identifiers where !product.identifiers.contains(identifier) {
                product.identifiers.append(identifier)
            }
            if product.sources.first == ref {
                let reading = SuggestionKindTable.reading(category: record.category)
                if reading != .unmapped || !product.kindProposed {
                    product.kindReading = reading
                    product.kindProposed = false
                    product.kindProposedBy = nil
                }
                product.name = record.name
                product.maker = record.maker
                product.makerKey = record.maker.map(DatasetText.makerKey) ?? ""
                product.category = record.category
                product.pageURL = record.pageURL
                product.affiliateURL = record.affiliateURL
                product.photoURL = record.photoURLs.first
                product.size = size(of: record, kind: product.kind)
            }
            addSighting(record, to: &product, seenAt: seenAt)
            for (field, value) in record.evidence { product.evidence["\(source).\(field)"] = value }
            applying(stamp, to: &product, ref: ref)
            products[index] = product
        }
        return products
    }

    private static func applying(_ stamp: SourceStamp?, to product: inout SuggestionProduct, ref: ProductSourceRef) {
        guard let stamp, let index = product.sources.firstIndex(of: ref) else { return }
        product.sources[index].fetchedAt = stamp.fetchedAt(of: ref.itemID)
        product.sources[index].expiresAt = stamp.expiresAt(of: ref.itemID)
        product.sources[index].termsVersion = stamp.termsVersion
    }

    private static func newProduct(_ record: FeedRecord, id: String, seenAt: Date) -> SuggestionProduct {
        let reading = SuggestionKindTable.reading(category: record.category)
        var product = SuggestionProduct(
            id: id, sources: [ProductSourceRef(source: record.source, itemID: record.itemID)],
            identifiers: record.identifiers, name: record.name, maker: record.maker, category: record.category,
            kindReading: reading, size: size(of: record, kind: reading.kind), prices: [], pageURL: record.pageURL,
            photoURL: record.photoURLs.first, affiliateURL: record.affiliateURL)
        addSighting(record, to: &product, seenAt: seenAt)
        for (field, value) in record.evidence { product.evidence["\(record.source).\(field)"] = value }
        return product
    }

    private static func addSighting(_ record: FeedRecord, to product: inout SuggestionProduct, seenAt: Date) {
        guard let price = record.price else { return }
        let last = product.prices.last { $0.pageURL == record.pageURL }
        if last?.price != price {
            product.prices.append(PriceSighting(price: price, seenAt: seenAt, pageURL: record.pageURL))
        }
    }

    /// `product` with a proposed kind: the kind, marked proposed with where it came from, and its size held out again
    /// against that kind.
    public static func proposing(
        _ reading: SuggestionKindReading, for product: SuggestionProduct, by origin: SuggestionKindOrigin = .model
    ) -> SuggestionProduct {
        var product = product
        product.kindReading = reading
        product.kindProposed = true
        product.kindProposedBy = origin
        if var size = product.size {
            size.heldOut = isHeldOut(size, kind: reading.kind)
            product.size = size
        }
        return product
    }
}

/// What the host stamps on each source entry of a pass: when it fetched them, how long the terms keep them fresh, and
/// the terms' version (decision 911).
public struct SourceStamp: Sendable, Equatable {
    public var fetchedAt: Date
    public var refreshDays: Int?
    public var termsVersion: String?

    /// Items fetched at another time than `fetchedAt`: a catalog header's `itemFetchTimes` (decision 1154).
    public var itemFetchTimes: [String: Date]

    public init(fetchedAt: Date, refreshDays: Int?, termsVersion: String?, itemFetchTimes: [String: Date] = [:]) {
        self.fetchedAt = fetchedAt
        self.refreshDays = refreshDays
        self.termsVersion = termsVersion
        self.itemFetchTimes = itemFetchTimes
    }

    /// `fetchedAt` plus `refreshDays` days; `nil` without `refreshDays`.
    public var expiresAt: Date? {
        refreshDays.map { fetchedAt.addingTimeInterval(Double($0) * 86_400) }
    }

    /// When `itemID` was fetched: its own time when the stamp gives one, else `fetchedAt`.
    public func fetchedAt(of itemID: String) -> Date { itemFetchTimes[itemID] ?? fetchedAt }

    /// `fetchedAt(of:)` plus `refreshDays` days; `nil` without `refreshDays`.
    public func expiresAt(of itemID: String) -> Date? {
        refreshDays.map { fetchedAt(of: itemID).addingTimeInterval(Double($0) * 86_400) }
    }
}
