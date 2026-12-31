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

    /// The size a record gives: the fields when they give a width or depth, else the description's lettered phrases,
    /// else, for a rug, a plan size in its name (decision 1140), else, for a plant, its height alone (decision 2146);
    /// nil when none does. Held out when some axis is far
    /// outside `kind`'s typical size.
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
        if size == nil { size = nameSize(record.name, kind: kind) }
        // A plant is chosen by its height, which many stores give alone (decision 2146); one whose kind a model has yet to
        // read keeps it too.
        if size == nil, kind == .plant || kind == nil {
            if let height {
                size = ProductSize(width: nil, depth: nil, height: height, readFrom: .fields)
            } else if let height = ProductDimensions.described(record.description).height {
                size = ProductSize(width: nil, depth: nil, height: height, readFrom: .text)
            }
        }
        if var found = size {
            found.heldOut = isHeldOut(found, kind: kind)
            size = found
        }
        return size
    }

    /// The plan size a rug's name gives (decision 1140): the longer length its width, since a rug is matched either way
    /// round, and no height; a round rug's diameter both. `nil` for any other kind, whose two lengths in a name may be a
    /// picture's width and height, and when the name gives none or several (decision 1091's reading).
    public static func nameSize(_ name: String, kind: FurnitureKind?) -> ProductSize? {
        guard kind == .rug, let plan = ProductDimensions.planSize(inName: name) else { return nil }
        var size = ProductSize(
            width: plan.longer, depth: plan.shorter, height: nil, readFrom: .name, isRound: plan.isRound ? true : nil)
        size.heldOut = isHeldOut(size, kind: kind)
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
        var places = Places(products)
        for record in records {
            let ref = ProductSourceRef(source: source, itemID: record.itemID)
            let id = productID(source: source, itemID: record.itemID)
            guard let index = places.index(of: ref, id: id, identifiers: record.identifiers, in: products) else {
                var made = newProduct(record, id: id, seenAt: seenAt)
                applying(stamp, to: &made, ref: ref)
                places.add(made, at: products.count)
                products.append(made)
                continue
            }
            var product = products[index]
            if !product.sources.contains(ref) { product.sources.append(ref) }
            // With a second entry, the first's own size, price and page, which the product shows, become its variant
            // before the others join; a product indexed before variants were kept gains them on its next pass.
            if product.sources.count > 1, product.variants == nil, let first = product.sources.first {
                product.variants = [seed(product, first)]
            }
            if product.id != id, !product.aliases.contains(id) { product.aliases.append(id) }
            for identifier in record.identifiers where !product.identifiers.contains(identifier) {
                product.identifiers.append(identifier)
            }
            if product.sources.first == ref {
                let reading = SuggestionKindTable.reading(name: record.name, category: record.category)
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
            let price = addSighting(record, ref: ref, to: &product, seenAt: seenAt)
            if product.variants != nil { upsertVariant(record, ref: ref, price: price, into: &product) }
            for (field, value) in record.evidence { product.evidence["\(source).\(field)"] = value }
            applying(stamp, to: &product, ref: ref)
            // Only what this record brought is new to the lookup.
            places.add(entry: ref, at: index)
            places.add(id: id, at: index)
            places.add(identifiers: record.identifiers, at: index)
            products[index] = product
        }
        return products
    }

    /// Where each product stands in a list, by what a record finds it by: the same product a search of the list from
    /// its start finds, without one search per record (decision 1763).
    private struct Places {
        private var byEntry: [ProductSourceRef: Int] = [:]
        private var byID: [String: Int] = [:]
        /// Every product with a strong identifier: two may share one and conflict in another.
        private var byIdentifier: [ProductIdentifier: Set<Int>] = [:]

        init(_ products: [SuggestionProduct]) {
            for (index, product) in products.enumerated() { add(product, at: index) }
        }

        mutating func add(_ product: SuggestionProduct, at index: Int) {
            for entry in product.sources { add(entry: entry, at: index) }
            add(id: product.id, at: index)
            for alias in product.aliases { add(id: alias, at: index) }
            add(identifiers: product.identifiers, at: index)
        }

        mutating func add(entry: ProductSourceRef, at index: Int) {
            byEntry[entry] = min(byEntry[entry] ?? index, index)
        }

        mutating func add(id: String, at index: Int) { byID[id] = min(byID[id] ?? index, index) }

        mutating func add(identifiers: [ProductIdentifier], at index: Int) {
            for identifier in identifiers where identifier.isStrong {
                byIdentifier[identifier, default: []].insert(index)
            }
        }

        /// The first product listing `entry`, else the first of that ID or alias, else the first `sameProduct` finds.
        func index(
            of entry: ProductSourceRef, id: String, identifiers: [ProductIdentifier], in products: [SuggestionProduct]
        ) -> Int? {
            if let index = byEntry[entry] ?? byID[id] { return index }
            let sharing = identifiers.filter(\.isStrong).reduce(into: Set<Int>()) {
                $0.formUnion(byIdentifier[$1] ?? [])
            }
            return sharing.sorted().first { ProductIdentifier.sameProduct(products[$0].identifiers, identifiers) }
        }
    }

    /// The variant of `product`'s first entry, from the fields it shows, which are that entry's.
    private static func seed(_ product: SuggestionProduct, _ first: ProductSourceRef) -> ProductVariant {
        ProductVariant(
            entry: first, name: product.name, size: product.size,
            price: product.prices.last { $0.pageURL == product.pageURL }, pageURL: product.pageURL,
            affiliateURL: product.affiliateURL)
    }

    /// `record`'s variant, at `price`, in place of any earlier one of its entry, in the order of the product's sources
    /// (decision 1141).
    private static func upsertVariant(
        _ record: FeedRecord, ref: ProductSourceRef, price: PriceSighting?, into product: inout SuggestionProduct
    ) {
        let variant = ProductVariant(
            entry: ref, name: record.name, size: size(of: record, kind: product.kind), price: price,
            pageURL: record.pageURL, affiliateURL: record.affiliateURL)
        var variants = (product.variants ?? []).filter { $0.entry != ref }
        variants.append(variant)
        let order = product.sources
        variants.sort { (order.firstIndex(of: $0.entry) ?? .max) < (order.firstIndex(of: $1.entry) ?? .max) }
        product.variants = variants
    }

    private static func applying(_ stamp: SourceStamp?, to product: inout SuggestionProduct, ref: ProductSourceRef) {
        guard let stamp, let index = product.sources.firstIndex(of: ref) else { return }
        product.sources[index].fetchedAt = stamp.fetchedAt(of: ref.itemID)
        product.sources[index].expiresAt = stamp.expiresAt(of: ref.itemID)
        product.sources[index].termsVersion = stamp.termsVersion
    }

    private static func newProduct(_ record: FeedRecord, id: String, seenAt: Date) -> SuggestionProduct {
        let reading = SuggestionKindTable.reading(name: record.name, category: record.category)
        var product = SuggestionProduct(
            id: id, sources: [ProductSourceRef(source: record.source, itemID: record.itemID)],
            identifiers: record.identifiers, name: record.name, maker: record.maker, category: record.category,
            kindReading: reading, size: size(of: record, kind: reading.kind), prices: [], pageURL: record.pageURL,
            photoURL: record.photoURLs.first, affiliateURL: record.affiliateURL)
        addSighting(record, ref: product.sources[0], to: &product, seenAt: seenAt)
        for (field, value) in record.evidence { product.evidence["\(record.source).\(field)"] = value }
        return product
    }

    /// Adds `record`'s price to the product's sightings when it changed, and returns the sighting its entry now has.
    /// An entry alone on its page has the last price seen there, though the record gives none. Entries that share a page
    /// are told apart by their variants: each is compared with its own variant's price, and one whose record gives no
    /// price has none, since a price seen on the page may be another size's (decision 1976).
    @discardableResult
    private static func addSighting(
        _ record: FeedRecord, ref: ProductSourceRef, to product: inout SuggestionProduct, seenAt: Date
    ) -> PriceSighting? {
        let variants = product.variants ?? []
        let sharesPage = variants.contains { $0.entry != ref && $0.pageURL == record.pageURL }
        let last: PriceSighting?
        if let own = variants.first(where: { $0.entry == ref }), own.pageURL == record.pageURL {
            last = own.price
        } else {
            last = sharesPage ? nil : product.prices.last { $0.pageURL == record.pageURL }
        }
        guard let price = record.price else { return sharesPage ? nil : last }
        if let last, last.price == price { return last }
        let sighting = PriceSighting(price: price, seenAt: seenAt, pageURL: record.pageURL)
        product.prices.append(sighting)
        return sighting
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
        product.size = sized(product.size, name: product.name, kind: reading.kind)
        product.variants = product.variants?.map { variant in
            var variant = variant
            variant.size = sized(variant.size, name: variant.name, kind: reading.kind)
            return variant
        }
        return product
    }

    /// `size` held out again against `kind`; with none, or one read from a name, the name's plan size for `kind`
    /// (decision 1140), so a product proposed a rug is sized by its name as a mapped one is.
    private static func sized(_ size: ProductSize?, name: String, kind: FurnitureKind?) -> ProductSize? {
        guard var size, size.readFrom != .name else { return nameSize(name, kind: kind) }
        // A height alone was kept while the kind was unknown, and is a size for a plant only (decision 2146).
        if size.width == nil, size.depth == nil, kind != .plant { return nameSize(name, kind: kind) }
        size.heldOut = isHeldOut(size, kind: kind)
        return size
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
