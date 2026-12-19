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
    }

    public var width: Double?
    public var depth: Double?
    public var height: Double?
    public var readFrom: Source
    /// More than 50% outside the kind's `typicalSize` on some axis: a likely misreading, held out of size matching.
    public var heldOut: Bool

    public init(width: Double?, depth: Double?, height: Double?, readFrom: Source, heldOut: Bool = false) {
        self.width = width
        self.depth = depth
        self.height = height
        self.readFrom = readFrom
        self.heldOut = heldOut
    }

    /// Width and depth both known and not held out: the size matching reads.
    public var isMatchable: Bool { width != nil && depth != nil && !heldOut }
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

    /// Removes the source entries `drop` names. When the first goes, so does its photo's address: `photoURL` is the
    /// first record's own, and the record that becomes first sets its own when it is next indexed (decision 1018).
    public mutating func removeSources(where drop: (ProductSourceRef) -> Bool) {
        let first = sources.first
        sources.removeAll(where: drop)
        if sources.first != first { photoURL = nil }
    }

    /// The latest price seen.
    public var latestPrice: PriceSighting? { prices.last }

    /// The latest price in US dollars, the currency budgets are in; nil when unpriced or priced in another.
    public var usdPrice: Money? {
        guard let price = latestPrice?.price, price.currency == "USD" else { return nil }
        return price
    }
}

/// `products.json`: every product, rewritten whole at the end of a pass.
public struct SuggestionProductsFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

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
    public var date: Date

    public init(
        productID: String, judgment: StyleJudgment, model: String, promptVersion: Int, promptHash: String,
        profileVersions: [String: Int], photoSHA256: String?, date: Date
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.productID = productID
        self.judgment = judgment
        self.model = model
        self.promptVersion = promptVersion
        self.promptHash = promptHash
        self.profileVersions = profileVersions
        self.photoSHA256 = photoSHA256
        self.date = date
    }

    /// The name of the made-up model, `stand-in` (decision 934): its judgments are never a real model's.
    public static let standInModel = "stand-in"

    /// Whether this judgment stands for a product judged under `hash` by the model `modelName`: the same prompt, and
    /// not a stand-in's made-up judgment under a real model's pass, which judges the product again (decision 934).
    public func isCurrent(promptHash hash: String, judgedBy modelName: String) -> Bool {
        promptHash == hash && (model != Self.standInModel || modelName == Self.standInModel)
    }
}
