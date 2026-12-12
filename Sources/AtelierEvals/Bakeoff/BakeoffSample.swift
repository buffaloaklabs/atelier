import AtelierCore
import Foundation

/// The bake-off's labeled sample (decision 782, changeable): eight kinds of thirty products, drawn with a seed from the
/// ABO listings that have a candidate kind, a photo and a parseable size. Labels key on it, so it is written once and
/// replaced only on request.
public struct BakeoffSample: Codable, Sendable, Equatable {
    /// One sampled product.
    public struct Product: Codable, Sendable, Equatable {
        public var listing: BakeoffListing
        /// The kind table's reading, the reference for the kind metric.
        public var kind: FurnitureKind
        /// The order the owner labels in: round the kinds, so the first twenty cover all eight.
        public var labelOrder: Int

        public init(listing: BakeoffListing, kind: FurnitureKind, labelOrder: Int) {
            self.listing = listing
            self.kind = kind
            self.labelOrder = labelOrder
        }
    }

    public var seed: UInt64
    /// The kinds drawn, most styled listings first.
    public var kinds: [FurnitureKind]
    /// Every product, by `labelOrder`.
    public var products: [Product]

    public init(seed: UInt64, kinds: [FurnitureKind], products: [Product]) {
        self.seed = seed
        self.kinds = kinds
        self.products = products
    }

    /// The listings the bake-off may draw: a candidate kind, a photo and a parseable size, by item ID.
    public static func eligible(_ listings: [BakeoffListing]) -> [(listing: BakeoffListing, kind: FurnitureKind)] {
        listings.compactMap { listing in
            guard listing.hasPhotoAndSize, case .kind(let kind) = ABOKindTable.kind(of: listing) else { return nil }
            return (listing, kind)
        }
        .sorted { $0.listing.itemID < $1.listing.itemID }
    }

    /// A listing's style for the strata: its first style value, folded; nil when it has none.
    static func stratum(of listing: BakeoffListing) -> String? {
        listing.styles.lazy.map(ABOStyleTable.fold).first { !$0.isEmpty }
    }

    /// Draws the sample: the `kinds` kinds with the most eligible listings that have a style value (ties by the kind's
    /// name); within each, `perKind` products drawn round the kind's `topStyles` most common style values, with at most
    /// `perKind × unlabeledShare` from listings with no style, the rest from its other styles when those run short.
    /// The same listings and seed always give the same sample, whatever their order.
    public static func draw(
        from listings: [BakeoffListing], seed: UInt64, kinds: Int = 8, perKind: Int = 30, topStyles: Int = 5,
        unlabeledShare: Double = 1.0 / 3
    ) -> BakeoffSample {
        var generator = SeededGenerator(seed: seed)
        let eligible = Self.eligible(listings)
        var byKind: [FurnitureKind: [BakeoffListing]] = [:]
        for entry in eligible { byKind[entry.kind, default: []].append(entry.listing) }
        var styledCounts: [(kind: FurnitureKind, count: Int)] = []
        for (kind, pool) in byKind {
            let count = pool.filter { stratum(of: $0) != nil }.count
            if count > 0 { styledCounts.append((kind, count)) }
        }
        styledCounts.sort { first, second in
            first.count != second.count ? first.count > second.count : first.kind.rawValue < second.kind.rawValue
        }
        let chosenKinds: [FurnitureKind] = styledCounts.prefix(kinds).map(\.kind)

        var drawn: [[BakeoffListing]] = []
        for kind in chosenKinds {
            let pool = byKind[kind, default: []]
            var strata: [String: [BakeoffListing]] = [:]
            var unstyled: [BakeoffListing] = []
            for listing in pool {
                if let style = stratum(of: listing) {
                    strata[style, default: []].append(listing)
                } else {
                    unstyled.append(listing)
                }
            }
            let byCount: [(style: String, count: Int)] = strata.map { ($0.key, $0.value.count) }
            let top: [String] = byCount.sorted { first, second in
                first.count != second.count ? first.count > second.count : first.style < second.style
            }
            .prefix(topStyles).map(\.style)
            var queues = top.map { strata[$0]!.shuffled(using: &generator) }
            let others = strata.keys.filter { !top.contains($0) }.sorted().flatMap { strata[$0]! }
                .shuffled(using: &generator)
            let unstyledShuffled = unstyled.shuffled(using: &generator)
            let unstyledQuota = min(Int((Double(perKind) * unlabeledShare).rounded(.down)), unstyledShuffled.count)

            var chosen: [BakeoffListing] = []
            let styledTarget = perKind - unstyledQuota
            var index = 0
            while chosen.count < styledTarget, queues.contains(where: { !$0.isEmpty }) {
                if !queues[index].isEmpty { chosen.append(queues[index].removeFirst()) }
                index = (index + 1) % queues.count
            }
            let leftover = queues.flatMap { $0 } + others
            chosen += leftover.prefix(max(0, styledTarget - chosen.count))
            chosen += unstyledShuffled.prefix(min(unstyledQuota, perKind - chosen.count))
            drawn.append(chosen.shuffled(using: &generator))
        }

        var products: [Product] = []
        for round in 0..<(drawn.map(\.count).max() ?? 0) {
            for (kindIndex, kind) in chosenKinds.enumerated() where round < drawn[kindIndex].count {
                products.append(Product(listing: drawn[kindIndex][round], kind: kind, labelOrder: products.count))
            }
        }
        return BakeoffSample(seed: seed, kinds: chosenKinds, products: products)
    }

    /// Up to `count` eligible listings outside `sample`, drawn with `seed`, for the sustained run.
    public static func throughputSet(
        from listings: [BakeoffListing], excluding sample: BakeoffSample, count: Int = 1000, seed: UInt64
    ) -> [BakeoffListing] {
        var generator = SeededGenerator(seed: seed ^ 0x5468_726F_7567_6870)
        let sampled = Set(sample.products.map(\.listing.itemID))
        return Array(
            eligible(listings).map(\.listing).filter { !sampled.contains($0.itemID) }.shuffled(using: &generator)
                .prefix(count))
    }

    /// The sample as written in `folder`.
    public static func load(_ folder: BakeoffFolder) throws -> BakeoffSample {
        try ContractCoding.decoder.decode(BakeoffSample.self, from: Data(contentsOf: folder.sample))
    }

    /// The throughput set as written in `folder`.
    public static func loadThroughput(_ folder: BakeoffFolder) throws -> [BakeoffListing] {
        try ContractCoding.decoder.decode([BakeoffListing].self, from: Data(contentsOf: folder.throughput))
    }
}

/// What `bakeoff count` counts, before any sample is drawn (decision 782): per product type and per candidate kind,
/// the listings, those with a style, a parseable size, a photo, and those the sample may draw; per kind, its style
/// values and how many listings carry each. Counts only, no product.
public struct BakeoffCounts: Codable, Sendable, Equatable {
    public struct Row: Codable, Sendable, Equatable {
        public var name: String
        public var listings = 0
        public var withStyle = 0
        public var withSize = 0
        public var withPhoto = 0
        /// A candidate kind, a photo and a parseable size.
        public var eligible = 0
        /// Eligible and with a style: what ranks a kind for the sample.
        public var eligibleWithStyle = 0

        public init(name: String) { self.name = name }

        mutating func add(_ listing: BakeoffListing, eligible isEligible: Bool) {
            listings += 1
            if !listing.styles.isEmpty { withStyle += 1 }
            if listing.size?.isParseable == true { withSize += 1 }
            if listing.photoPath != nil { withPhoto += 1 }
            if isEligible {
                eligible += 1
                if !listing.styles.isEmpty { eligibleWithStyle += 1 }
            }
        }
    }

    public struct StyleCount: Codable, Sendable, Equatable {
        /// The style value, folded.
        public var style: String
        public var count: Int
        /// The profile `ABOStyleTable` maps it to, if any.
        public var profileID: String?
    }

    public var listings: Int
    /// Every product type, most listings first.
    public var productTypes: [Row]
    /// The candidate kinds, most eligible styled listings first.
    public var kinds: [Row]
    /// Per kind (its raw value), its style values, most common first.
    public var styles: [String: [StyleCount]]

    public init(listings: [BakeoffListing]) {
        self.listings = listings.count
        var types: [String: Row] = [:]
        var kinds: [FurnitureKind: Row] = [:]
        var styles: [FurnitureKind: [String: Int]] = [:]
        for listing in listings {
            let type = listing.productTypes.first ?? "(none)"
            let reading = ABOKindTable.kind(of: listing)
            let isEligible: Bool
            if case .kind = reading { isEligible = listing.hasPhotoAndSize } else { isEligible = false }
            types[type, default: Row(name: type)].add(listing, eligible: isEligible)
            guard case .kind(let kind) = reading else { continue }
            kinds[kind, default: Row(name: kind.rawValue)].add(listing, eligible: isEligible)
            for style in Set(listing.styles.map(ABOStyleTable.fold)) where !style.isEmpty {
                styles[kind, default: [:]][style, default: 0] += 1
            }
        }
        productTypes = types.values.sorted { ($0.listings, $1.name) > ($1.listings, $0.name) }
        self.kinds = kinds.values.sorted {
            ($0.eligibleWithStyle, $1.name) > ($1.eligibleWithStyle, $0.name)
        }
        self.styles = Dictionary(
            uniqueKeysWithValues: styles.map { kind, counts in
                (
                    kind.rawValue,
                    counts.map {
                        StyleCount(style: $0.key, count: $0.value, profileID: ABOStyleTable.profile(for: $0.key))
                    }
                    .sorted { ($0.count, $1.style) > ($1.count, $0.style) }
                )
            })
    }
}
