import AtelierCore
import Foundation

/// The bake-off's top-up set (decision 856): about 56 products for the styles the labeling set's 120 barely covered,
/// drawn with a seed by the words of each style, kept in `topup.json` beside the sample. It never changes the sample,
/// its order or the owner's labels; its products' labels join the same `labels.json`.
public struct BakeoffTopUp: Codable, Sendable, Equatable {
    /// One drawn product.
    public struct Product: Codable, Sendable, Equatable {
        public var listing: BakeoffListing
        /// The kind table's reading.
        public var kind: FurnitureKind
        /// The order the page shows it in, the profiles interleaved so no run of one style gives it away.
        public var labelOrder: Int
        /// The profile whose words drew it. The page never shows it; the owner's label is what counts.
        public var profileID: String
        /// Whether ABO's own `style` value carried the words, not only the name, keywords or bullets.
        public var styleTagged: Bool

        public init(listing: BakeoffListing, kind: FurnitureKind, labelOrder: Int, profileID: String, styleTagged: Bool)
        {
            self.listing = listing
            self.kind = kind
            self.labelOrder = labelOrder
            self.profileID = profileID
            self.styleTagged = styleTagged
        }

        /// The product as the labeling page and the metrics read a sampled one.
        public var sampleProduct: BakeoffSample.Product {
            BakeoffSample.Product(listing: listing, kind: kind, labelOrder: labelOrder)
        }
    }

    /// One profile's share of the top-up and the words that find its products.
    public struct Quota: Sendable, Equatable {
        public var profileID: String
        public var count: Int
        /// Matched as whole words, one after another, folded as `ABOKindTable.words` folds them.
        public var phrases: [String]
    }

    /// The draw's seed, as the owner approved it.
    public static let defaultSeed: UInt64 = 20_261_212

    /// The approved top-up, in the order drawn (decision 856): six each of eight styles, five Art Deco and three
    /// Mediterranean. The words are strict: "glam", "rattan", "minimal" and "metal frame" found too many products of
    /// other styles to be used.
    public static let quotas: [Quota] = [
        Quota(profileID: "japandi", count: 6, phrases: ["japandi", "japanese", "zen", "wabi sabi"]),
        Quota(profileID: "scandinavian", count: 6, phrases: ["scandinavian", "nordic", "danish", "scandi"]),
        Quota(profileID: "coastal", count: 6, phrases: ["coastal", "beach", "nautical", "seaside", "hamptons"]),
        Quota(profileID: "mediterranean", count: 3, phrases: ["mediterranean", "spanish", "tuscan", "wrought iron"]),
        Quota(
            profileID: "art-deco", count: 5, phrases: ["art deco", "deco", "gatsby", "fluted", "hollywood regency"]),
        Quota(profileID: "retro", count: 6, phrases: ["retro", "space age", "1970s", "1960s"]),
        Quota(
            profileID: "rustic", count: 6,
            phrases: ["rustic", "reclaimed", "cabin", "lodge", "barnwood", "live edge"]),
        Quota(profileID: "industrial", count: 6, phrases: ["industrial", "pipe", "loft"]),
        Quota(
            profileID: "eclectic-bohemian", count: 6,
            phrases: ["bohemian", "boho", "eclectic", "global", "kilim", "moroccan"]),
        Quota(profileID: "minimalist", count: 6, phrases: ["minimalist", "minimalism"]),
    ]

    public var seed: UInt64
    /// Every product, by `labelOrder`.
    public var products: [Product]

    public init(seed: UInt64, products: [Product]) {
        self.seed = seed
        self.products = products
    }

    /// The products as the labeling page and the metrics read sampled ones.
    public var sampleProducts: [BakeoffSample.Product] { products.map(\.sampleProduct) }

    /// Draws the top-up from the listings `BakeoffSample.eligible` admits, leaving out every product of `sample`.
    /// For each quota in order: the listings whose style, name, keywords or bullets hold one of its phrases; those
    /// whose `style` holds one when there are at least `count` of them, else all; taken round their kinds in an order
    /// drawn from the seed, each kind's listings shuffled, no product drawn for two profiles. The same listings, sample
    /// and seed always give the same top-up, whatever their order. A profile with too few matches gets fewer.
    public static func draw(
        from listings: [BakeoffListing], excluding sample: BakeoffSample, seed: UInt64 = defaultSeed,
        quotas: [Quota] = quotas
    ) -> BakeoffTopUp {
        var generator = SeededGenerator(seed: seed)
        let sampled = Set(sample.products.map(\.listing.itemID))
        let eligible = BakeoffSample.eligible(listings).filter { !sampled.contains($0.listing.itemID) }
        let phrases = quotas.map { $0.phrases.map(ABOKindTable.words) }
        var hits: [[(listing: BakeoffListing, kind: FurnitureKind, styleTagged: Bool)]] = quotas.map { _ in [] }
        for entry in eligible {
            let listing = entry.listing
            let styleWords = ABOKindTable.words(listing.styles.joined(separator: " "))
            let textWords = ABOKindTable.words(
                ([listing.name ?? ""] + listing.keywords + listing.bulletPoints).joined(separator: " "))
            for (index, needles) in phrases.enumerated() {
                let inStyle = needles.contains { contains($0, in: styleWords) }
                if inStyle || needles.contains(where: { contains($0, in: textWords) }) {
                    hits[index].append((listing, entry.kind, inStyle))
                }
            }
        }
        var taken: Set<String> = []
        var drawn: [(listing: BakeoffListing, kind: FurnitureKind, profileID: String, styleTagged: Bool)] = []
        for (index, quota) in quotas.enumerated() {
            let tagged = hits[index].filter(\.styleTagged)
            let pool = tagged.count >= quota.count ? tagged : hits[index]
            var byKind: [FurnitureKind: [(listing: BakeoffListing, styleTagged: Bool)]] = [:]
            for hit in pool { byKind[hit.kind, default: []].append((hit.listing, hit.styleTagged)) }
            let kinds = byKind.keys.sorted { $0.rawValue < $1.rawValue }
            for kind in kinds { byKind[kind]!.shuffle(using: &generator) }
            let order = kinds.shuffled(using: &generator)
            var chosen = 0
            while chosen < quota.count, order.contains(where: { !(byKind[$0]?.isEmpty ?? true) }) {
                for kind in order where chosen < quota.count {
                    while let first = byKind[kind]?.first, taken.contains(first.listing.itemID) {
                        byKind[kind]!.removeFirst()
                    }
                    guard let next = byKind[kind]?.first else { continue }
                    byKind[kind]!.removeFirst()
                    taken.insert(next.listing.itemID)
                    drawn.append((next.listing, kind, quota.profileID, next.styleTagged))
                    chosen += 1
                }
            }
        }
        let products = drawn.shuffled(using: &generator).enumerated().map { order, entry in
            Product(
                listing: entry.listing, kind: entry.kind, labelOrder: order, profileID: entry.profileID,
                styleTagged: entry.styleTagged)
        }
        return BakeoffTopUp(seed: seed, products: products)
    }

    /// Whether `needle`'s words appear one after another in `words`.
    static func contains(_ needle: [String], in words: [String]) -> Bool {
        guard !needle.isEmpty, words.count >= needle.count else { return false }
        return (0...(words.count - needle.count)).contains { Array(words[$0..<($0 + needle.count)]) == needle }
    }

    /// The top-up as written in `folder`.
    public static func load(_ folder: BakeoffFolder) throws -> BakeoffTopUp {
        try ContractCoding.decoder.decode(BakeoffTopUp.self, from: Data(contentsOf: folder.topUp))
    }

    /// The top-up in `folder`, or nil when none has been drawn.
    public static func loadIfDrawn(_ folder: BakeoffFolder) throws -> BakeoffTopUp? {
        guard FileManager.default.fileExists(atPath: folder.topUp.path) else { return nil }
        return try load(folder)
    }
}
