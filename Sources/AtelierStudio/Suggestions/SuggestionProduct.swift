import AtelierCore
import Foundation

/// A source's record of a product: which source, and its own ID there, and when the host last fetched it and when that
/// expires (decision 911). Two refs are equal when their source and item ID are, whatever their stamps, so a refreshed
/// record never looks like a new source entry.
public struct ProductSourceRef: Codable, Sendable, Equatable, Hashable {
    public var source: String
    public var itemID: String
    /// When the host fetched this record in a pass; `nil` for a record read before stamps existed.
    public var fetchedAt: Date?
    /// `fetchedAt` plus the source's `refreshDays`; `nil` when the terms set no limit.
    public var expiresAt: Date?
    /// The version of the source's terms the record was fetched under.
    public var termsVersion: String?

    public init(
        source: String, itemID: String, fetchedAt: Date? = nil, expiresAt: Date? = nil, termsVersion: String? = nil
    ) {
        self.source = source
        self.itemID = itemID
        self.fetchedAt = fetchedAt
        self.expiresAt = expiresAt
        self.termsVersion = termsVersion
    }

    public static func == (lhs: ProductSourceRef, rhs: ProductSourceRef) -> Bool {
        lhs.source == rhs.source && lhs.itemID == rhs.itemID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(source)
        hasher.combine(itemID)
    }
}

/// A product's measured size, in meters, read by Core from a source's fields or its description (decision 868).
public struct ProductSize: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable {
        /// The source's structured size fields.
        case fields
        /// Lettered dimension phrases in the description (`ProductDimensions.phrases(in:)`).
        case text
        /// The product's page, read when the owner asked (`PageSizeRecord`, decision 983); never in `products.json`.
        case page
        /// A plan size in the product's name, `9'3" X 13'` or `7'10" Round`, read for a rug alone (decision 1140).
        case name
    }

    public var width: Double?
    public var depth: Double?
    public var height: Double?
    public var readFrom: Source
    /// More than 50% outside the kind's `typicalSize` on some axis: a likely misreading, held out of size matching.
    public var heldOut: Bool
    /// A round rug's size, its diameter both its width and depth (decision 1140); `nil` for any other.
    public var isRound: Bool?

    public init(
        width: Double?, depth: Double?, height: Double?, readFrom: Source, heldOut: Bool = false, isRound: Bool? = nil
    ) {
        self.width = width
        self.depth = depth
        self.height = height
        self.readFrom = readFrom
        self.heldOut = heldOut
        self.isRound = isRound
    }

    /// Whether `other` gives the same width and depth, within a millimeter, either way round: two sizes of a product
    /// that read the same are one size (decision 1141). Sizes that lack one of the two are the same when each
    /// measurement is, the height too (decision 2146).
    public func isSamePlanSize(as other: ProductSize) -> Bool {
        guard let width, let depth, let otherWidth = other.width, let otherDepth = other.depth else {
            return [(self.width, other.width), (self.depth, other.depth), (height, other.height)].allSatisfy { a, b in
                guard let a, let b else { return a == nil && b == nil }
                return abs(a - b) < 0.001
            }
        }
        let straight = abs(width - otherWidth) < 0.001 && abs(depth - otherDepth) < 0.001
        let across = abs(width - otherDepth) < 0.001 && abs(depth - otherWidth) < 0.001
        return (straight || across) && (isRound == true) == (other.isRound == true)
    }

    /// Whether matching may read this size for a product of `kind`: not held out, with the measurements that kind is
    /// chosen by (decision 2146). That is width and depth for most. A light is often sold by its width and height, its
    /// shade round; a mirror or a picture hangs flat, so its depth decides nothing; and a plant is sold by its height.
    /// Matching compares the measurements the size has and the list shows "?" for the rest.
    public func isMatchable(as kind: FurnitureKind?) -> Bool {
        guard !heldOut else { return false }
        if width != nil && depth != nil { return true }
        switch kind {
        case .tableLamp, .floorLamp, .wallLamp, .ceilingLight: return (width != nil || depth != nil) && height != nil
        case .mirror, .wallArt: return width != nil && height != nil
        case .plant: return height != nil
        default: return false
        }
    }
}

/// One size of a product sold in several (decision 1141): a catalog entry merged into the product, with its own size,
/// price and page, or one size its page lists. Kept on `SuggestionProduct.variants` while the product has more than
/// one entry; matching chooses the one closest to the item.
public struct ProductVariant: Codable, Sendable, Equatable {
    /// The entry it was read from: its source and item ID, without the host's stamps, which the product's own
    /// `sources` keep. For a size read from a page, the product's first entry.
    public var entry: ProductSourceRef
    /// The entry's name as written, which may hold its size (`Example Rug - 9'3" X 13'`).
    public var name: String
    /// Its size as read, held out against the product's kind as the product's own is; `nil` when none could be read.
    public var size: ProductSize?
    /// Its latest price, with the page it was seen on.
    public var price: PriceSighting?
    public var pageURL: String
    public var affiliateURL: String?

    public init(
        entry: ProductSourceRef, name: String, size: ProductSize?, price: PriceSighting?, pageURL: String,
        affiliateURL: String? = nil
    ) {
        self.entry = ProductSourceRef(source: entry.source, itemID: entry.itemID)
        self.name = name
        self.size = size
        self.price = price
        self.pageURL = pageURL
        self.affiliateURL = affiliateURL
    }
}

/// Where a proposed kind came from (decision 1121).
public enum SuggestionKindOrigin: String, Codable, Sendable, Equatable {
    /// A kind model's answer, the kind model's or the fallback's.
    case model
    /// `SuggestionKindKeywords`' reading of the product's name and category, after the models refused it.
    case keywords
}

/// One product of the suggestion index, in Drawing Room's vocabulary (the suggestions design, 5.2 and 5.4): its kind,
/// its measured size and where it was read, its identifiers, maker and name as written, its price sightings, its page,
/// its photo and each source's evidence. Its ID never changes once given.
public struct SuggestionProduct: Codable, Sendable, Equatable, Identifiable {
    /// `<source>-<first 10 hex of the SHA-256 of the source's item ID>`.
    public var id: String
    /// The IDs of records from other sources merged into this one by a strong identifier.
    public var aliases: [String]
    /// The records it was read from; the first is the one whose fields it shows.
    public var sources: [ProductSourceRef]
    public var identifiers: [ProductIdentifier]
    public var name: String
    public var maker: String?
    /// The maker folded for identity, as `DatasetText.makerKey` folds it; empty without a maker.
    public var makerKey: String
    public var category: String?
    public var kindReading: SuggestionKindReading
    /// Whether the kind is the kind proposer's, not the category table's.
    public var kindProposed: Bool
    /// Where a proposed kind came from: a model, or the keyword table after the models refused (decision 1121). nil
    /// for a kind the category table gave, and for one proposed before this was recorded, which a model proposed. No
    /// rule, score, matcher or prompt reads it; `suggestions status` counts it.
    public var kindProposedBy: SuggestionKindOrigin?
    public var size: ProductSize?
    /// Each price seen, oldest first; a sighting is added only when the price changed.
    public var prices: [PriceSighting]
    public var pageURL: String
    /// An address the owner may open in place of `pageURL`, such as a tracking link (decision 946).
    public var affiliateURL: String?
    /// The source's main photo's address.
    public var photoURL: String?
    /// Each source's own fields, `<source>.<field>` to the value as written: style, material, color.
    public var evidence: [String: String]
    /// Each entry's own size, price and page while the product has more than one entry, in the order of `sources`
    /// (decision 1141); `nil` for a product of one entry, whose own fields are its one size, and for one indexed before
    /// variants were kept, until its next pass.
    public var variants: [ProductVariant]?
    /// The entry `presenting(_:)` shows the product as; `nil` in the index, so `products.json` never holds it (decision
    /// 1976).
    public private(set) var presentedEntry: ProductSourceRef?

    public init(
        id: String, aliases: [String] = [], sources: [ProductSourceRef], identifiers: [ProductIdentifier],
        name: String, maker: String?, category: String?, kindReading: SuggestionKindReading,
        kindProposed: Bool = false, size: ProductSize?, prices: [PriceSighting], pageURL: String, photoURL: String?,
        evidence: [String: String] = [:], affiliateURL: String? = nil
    ) {
        self.affiliateURL = affiliateURL
        self.id = id
        self.aliases = aliases
        self.sources = sources
        self.identifiers = identifiers
        self.name = name
        self.maker = maker
        self.makerKey = maker.map(DatasetText.makerKey) ?? ""
        self.category = category
        self.kindReading = kindReading
        self.kindProposed = kindProposed
        self.size = size
        self.prices = prices
        self.pageURL = pageURL
        self.photoURL = photoURL
        self.evidence = evidence
    }

    public var kind: FurnitureKind? { kindReading.kind }

    /// Removes the source entries `drop` names, with what the index keeps of each (decisions 1585 and 1590): its
    /// variant, the prices seen on pages no entry left has, and its source's evidence when the source has no other
    /// entry. When the first goes, the product shows the next entry's name, size, page and affiliate address, from its
    /// variant, and no photo: `photoURL` is the first record's own, and the record that becomes first sets its own when
    /// it is next indexed (decision 1018). A variant stays while its entry does; `drop` is never asked about a variant's
    /// own entry, which has no `expiresAt`. A variant whose entry went earlier goes too, whatever `drop`
    /// names. The maker, category, kind and identifiers are kept once for the product and not per entry, so they stay
    /// until then, as every field does for a product indexed before variants were kept.
    public mutating func removeSources(where drop: (ProductSourceRef) -> Bool) {
        let gone = sources.filter(drop)
        let first = sources.first
        sources.removeAll(where: drop)
        let lostFirst = sources.first != first
        if lostFirst { photoURL = nil }
        for source in Set(gone.map(\.source)) where !sources.contains(where: { $0.source == source }) {
            evidence = evidence.filter { !$0.key.hasPrefix("\(source).") }
        }
        guard let known = variants else { return }
        let left = known.filter { sources.contains($0.entry) }
        guard lostFirst || left.count < known.count else { return }
        if lostFirst, let next = left.first(where: { $0.entry == sources.first }) {
            name = next.name
            size = next.size
            pageURL = next.pageURL
            affiliateURL = next.affiliateURL
        }
        var stalePages = Set(known.filter { !sources.contains($0.entry) }.map(\.pageURL))
        stalePages.subtract(left.map(\.pageURL))
        stalePages.remove(pageURL)
        prices.removeAll { stalePages.contains($0.pageURL) }
        // A page an entry left shares with one that went: only the prices the entries left have are known to be theirs
        // (decision 1976).
        let gonePages = Set(known.filter { !sources.contains($0.entry) }.map(\.pageURL))
        let sharedPages = gonePages.intersection(left.map(\.pageURL))
        if !sharedPages.isEmpty {
            let own = left.compactMap(\.price)
            prices.removeAll { sharedPages.contains($0.pageURL) && !own.contains($0) }
        }
        variants = left.count < 2 ? nil : left
    }

    /// The entry whose size, price and page the product shows: the variant it presents, else its first entry.
    public var shownEntry: ProductSourceRef? {
        if let presentedEntry { return sources.first { $0 == presentedEntry } ?? sources.first }
        let shown = variants?.first {
            $0.pageURL == pageURL && $0.size == size && $0.affiliateURL == affiliateURL
                && $0.price?.price == latestPrice?.price
        }
        return shown.flatMap { shown in sources.first { $0 == shown.entry } } ?? sources.first
    }

    /// The sizes matching chooses among (decision 1141): the variants whose size is matchable, when the product has at
    /// least two variants; else none, and the product's own size stands.
    public var sizeVariants: [ProductVariant] {
        guard let variants, variants.count > 1 else { return [] }
        return variants.filter { $0.size?.isMatchable(as: kind) == true }
    }

    /// How many distinct plan sizes `variants` give.
    public static func distinctSizeCount(_ variants: [ProductVariant]) -> Int {
        var distinct: [ProductSize] = []
        for size in variants.compactMap(\.size) where !distinct.contains(where: { $0.isSamePlanSize(as: size) }) {
            distinct.append(size)
        }
        return distinct.count
    }

    /// The product as one of its sizes shows it (decision 1141): that size, its price and its page, the rest as it is.
    public func presenting(_ variant: ProductVariant) -> SuggestionProduct {
        var shown = self
        shown.size = variant.size
        shown.pageURL = variant.pageURL
        shown.affiliateURL = variant.affiliateURL
        shown.prices = variant.price.map { [$0] } ?? []
        shown.presentedEntry = variant.entry
        return shown
    }

    /// The latest price seen on the product's own page; the latest seen on any when none was seen there (decision 1585).
    /// A product sold in several sizes keeps a sighting for each size's page, so the last one may be another size's.
    /// When several entries share that page, it is the first entry's own, whose fields the product shows, or none
    /// (decision 1976).
    public var latestPrice: PriceSighting? {
        if presentedEntry == nil, let first = variants?.first(where: { $0.entry == sources.first }),
            first.pageURL == pageURL,
            variants?.contains(where: { $0.entry != first.entry && $0.pageURL == pageURL }) == true
        {
            return first.price
        }
        return prices.last { $0.pageURL == pageURL } ?? prices.last
    }

    /// The latest price in US dollars, the currency budgets are in; nil when unpriced or priced in another.
    public var usdPrice: Money? {
        guard let price = latestPrice?.price, price.currency == "USD" else { return nil }
        return price
    }
}

/// `products.json`: every product, rewritten whole at the end of a pass.
///
/// Version 2 adds a product's `variants` and a size read from a name (decision 1141); version 1 is still read.
public struct SuggestionProductsFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var products: [SuggestionProduct]

    public init(products: [SuggestionProduct]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.products = products
    }
}

/// One line of `judgments.jsonl`: a product's style judgment and what it was judged with (the suggestions design, 5.3).
public struct SuggestionJudgmentLine: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var productID: String
    public var judgment: StyleJudgment
    public var model: String
    public var promptVersion: Int
    /// The prompt's hash over its version, text and each profile's ID and `version`.
    public var promptHash: String
    /// Each profile's `version` when judged, by ID; a profile whose version changed makes its verdict stale.
    public var profileVersions: [String: Int]
    /// The photo's SHA-256 when one was sent.
    public var photoSHA256: String?
    /// The address that photo was read from, so that a later pass shares the judgment only while the product still
    /// shows it (decision 2143); nil in a line written before it was kept. Optional, so it raises no version.
    public var photoURL: String?
    /// The product whose judgment this is, when the two show one photo and no call was made for this one (decision
    /// 2143); nil when the judge was asked about this product. Optional, so it raises no version.
    public var sharedFrom: String?
    public var date: Date

    public init(
        productID: String, judgment: StyleJudgment, model: String, promptVersion: Int, promptHash: String,
        profileVersions: [String: Int], photoSHA256: String?, photoURL: String? = nil, sharedFrom: String? = nil,
        date: Date
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.productID = productID
        self.judgment = judgment
        self.model = model
        self.promptVersion = promptVersion
        self.promptHash = promptHash
        self.profileVersions = profileVersions
        self.photoSHA256 = photoSHA256
        self.photoURL = photoURL
        self.sharedFrom = sharedFrom
        self.date = date
    }

    /// This judgment given to another product that shows the same photo (decision 2143).
    func shared(with productID: String, at date: Date) -> SuggestionJudgmentLine {
        var line = self
        line.productID = productID
        line.sharedFrom = sharedFrom ?? self.productID
        line.date = date
        return line
    }

    /// The profiles the judge was asked about and gave no verdict for, by ID: only ever the personal profile, whose
    /// missing verdict alone does not refuse an answer (decision 1594).
    public var unjudgedProfiles: [String] {
        profileVersions.keys.filter { judgment.verdicts[$0] == nil }.sorted()
    }

    /// The name of the made-up model, `stand-in` (decision 934): its judgments are never a real model's.
    public static let standInModel = "stand-in"

    /// Whether this judgment stands for a product judged under `hash` by the model `modelName`: the same prompt, and
    /// not a stand-in's made-up judgment under a real model's pass, which judges the product again (decision 934).
    public func isCurrent(promptHash hash: String, judgedBy modelName: String) -> Bool {
        promptHash == hash && (model != Self.standInModel || modelName == Self.standInModel)
    }

    /// Whether this judgment stands when `later` was made after it: it saw the product's photo, `later` read its text
    /// alone, and both answered the same prompt (decision 1417). A stand-in's judgment never does.
    func outweighs(_ later: SuggestionJudgmentLine) -> Bool {
        photoSHA256 != nil && later.photoSHA256 == nil && promptHash == later.promptHash && model != Self.standInModel
    }
}
