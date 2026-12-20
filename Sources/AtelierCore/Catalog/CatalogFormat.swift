import Foundation

/// What a source's terms allow, as a catalog file's header states them (decision 910). The host writes the header; these
/// fields are the only authority for a source's terms (decision 912). Core only carries them: nothing here measures.
public struct CatalogTerms: Codable, Sendable, Equatable {
    /// How the source's data may be fetched, least to most permissive in the order `none`, `feed`, `allowed`.
    public enum AutomatedAccess: String, Codable, Sendable, CaseIterable {
        /// Pages the owner sends only.
        case none
        /// The merchant's published feed or API.
        case feed
        /// A crawl within limits.
        case allowed
    }

    /// Whether products may be kept between passes.
    public var mayStoreProducts: Bool
    /// Whether a judged photo may be kept.
    public var mayKeepPhotos: Bool
    /// Whether a model may be kept.
    public var mayKeepModels: Bool
    /// Whether products may be shown in the studio.
    public var mayShowInApp: Bool
    /// How many days a pass stays fresh; `nil` for no limit.
    public var refreshDays: Int?
    /// How many days the source allows before a product it dropped must be gone; `nil` for no deadline.
    public var removalDeadlineDays: Int?
    public var automatedAccess: AutomatedAccess
    /// The words the source requires near its products; `nil` when it requires none.
    public var attribution: String?

    public init(
        mayStoreProducts: Bool, mayKeepPhotos: Bool, mayKeepModels: Bool, mayShowInApp: Bool, refreshDays: Int? = nil,
        removalDeadlineDays: Int? = nil, automatedAccess: AutomatedAccess = .feed, attribution: String? = nil
    ) {
        self.mayStoreProducts = mayStoreProducts
        self.mayKeepPhotos = mayKeepPhotos
        self.mayKeepModels = mayKeepModels
        self.mayShowInApp = mayShowInApp
        self.refreshDays = refreshDays
        self.removalDeadlineDays = removalDeadlineDays
        self.automatedAccess = automatedAccess
        self.attribution = attribution
    }
}

/// Why a catalog line does not validate.
public struct CatalogFormatError: Error, Sendable, Equatable, CustomStringConvertible {
    public var issues: [ValidationIssue]

    public init(issues: [ValidationIssue]) { self.issues = issues }

    public var description: String { issues.map(\.description).joined(separator: "; ") }
}

/// A catalog file's first line (decision 910): the source, the version of its terms, whether the file lists the whole
/// catalog, and the terms.
public struct CatalogHeader: Codable, Sendable, Equatable {
    public static let currentFormatVersion = 1
    /// The longest a source's name may be.
    public static let maximumSourceLength = 40
    /// A source's name: lowercase letters, digits and hyphens, at most 40.
    public static let sourcePattern = "^[a-z0-9-]{1,40}$"

    public var formatVersion: Int
    /// The source's name, which is also the folder its files sit in.
    public var source: String
    public var termsVersion: String
    /// Whether the pass reached the end of the feed; only a complete file may drop products it does not list
    /// (decision 911).
    public var complete: Bool
    public var terms: CatalogTerms
    /// When the host fetched the file's data, so a file indexed late is stamped by when it was fetched (decision 917).
    /// Written by the host; a file without it was written before the field existed.
    public var fetchedAt: Date?
    /// The products fetched later than `fetchedAt`, by when (decision 1154): a program plugin's catalog read over
    /// several runs of one pass carries each product's own fetch time, `fetchedAt` being the oldest. A product listed in
    /// none was fetched at `fetchedAt`. Written by the host; a reader that ignores it stamps every product with
    /// `fetchedAt`, which expires a product early and never late.
    public var laterFetches: [CatalogFetchGroup]?

    public init(
        formatVersion: Int = CatalogHeader.currentFormatVersion, source: String, termsVersion: String,
        complete: Bool, terms: CatalogTerms, fetchedAt: Date? = nil, laterFetches: [CatalogFetchGroup]? = nil
    ) {
        self.formatVersion = formatVersion
        self.source = source
        self.termsVersion = termsVersion
        self.complete = complete
        self.terms = terms
        self.fetchedAt = fetchedAt
        self.laterFetches = laterFetches
    }

    /// Each item's fetch time where `laterFetches` gives one later than `fetchedAt`; an item absent here was fetched
    /// at `fetchedAt`. A time that is not later than `fetchedAt` is not read, so a header never stamps a product
    /// fresher than the file says unless the host wrote it so.
    public var itemFetchTimes: [String: Date] {
        guard let fetchedAt, let laterFetches else { return [:] }
        var times: [String: Date] = [:]
        for group in laterFetches where group.fetchedAt > fetchedAt {
            for item in group.itemIDs { times[item] = max(times[item] ?? group.fetchedAt, group.fetchedAt) }
        }
        return times
    }

    /// Whether `source` is a valid source name.
    public static func isValidSource(_ source: String) -> Bool {
        !source.isEmpty && source.utf8.count <= maximumSourceLength
            && source.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }
    }

    public func issues() -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if formatVersion != Self.currentFormatVersion {
            issues.append(ValidationIssue(path: "/formatVersion", problem: "must be \(Self.currentFormatVersion)"))
        }
        if !Self.isValidSource(source) {
            issues.append(
                ValidationIssue(
                    path: "/source", problem: "must be 1 to \(Self.maximumSourceLength) of a-z, 0-9 and hyphen"))
        }
        if termsVersion.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(ValidationIssue(path: "/termsVersion", problem: "must not be empty"))
        }
        if let days = terms.refreshDays, days < 1 {
            issues.append(ValidationIssue(path: "/terms/refreshDays", problem: "must be at least 1"))
        }
        if let days = terms.removalDeadlineDays, days < 1 {
            issues.append(ValidationIssue(path: "/terms/removalDeadlineDays", problem: "must be at least 1"))
        }
        return issues
    }

    /// This header, or the problems that refuse it.
    public func validated() throws -> CatalogHeader {
        let found = issues()
        guard found.isEmpty else { throw CatalogFormatError(issues: found) }
        return self
    }
}

/// Products a catalog file's header says were fetched at one time (decision 1154).
public struct CatalogFetchGroup: Codable, Sendable, Equatable {
    public var fetchedAt: Date
    public var itemIDs: [String]

    public init(fetchedAt: Date, itemIDs: [String]) {
        self.fetchedAt = fetchedAt
        self.itemIDs = itemIDs
    }
}

/// A price as a source lists it: the amount as decimal text, so no floating point touches it.
public struct CatalogOffer: Codable, Sendable, Equatable {
    /// A plain decimal, `1899.00`.
    public var amount: String
    /// An ISO 4217 code.
    public var currency: String
    public var availability: String?
    public var seenAt: Date?

    public init(amount: String, currency: String, availability: String? = nil, seenAt: Date? = nil) {
        self.amount = amount
        self.currency = currency
        self.availability = availability
        self.seenAt = seenAt
    }
}

/// A photo or a model a source lists.
public struct CatalogMedia: Codable, Sendable, Equatable {
    public var url: String
    public var license: String?
    /// For a model, `glb` or `usdz`.
    public var format: String?
    public var detail: String?

    public init(url: String, license: String? = nil, format: String? = nil, detail: String? = nil) {
        self.url = url
        self.license = license
        self.format = format
        self.detail = detail
    }
}

/// A named axis a product comes in, with its values.
public struct CatalogOption: Codable, Sendable, Equatable {
    public var name: String
    public var values: [String]

    public init(name: String, values: [String]) {
        self.name = name
        self.values = values
    }
}

/// One identifier a source gives: `gtin`, `mpn` (read with the product's `maker`), `asin` or the source's own `sku`.
public struct CatalogIdentifier: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case gtin, mpn, asin, sku
    }

    public var kind: Kind
    public var value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }
}

/// A product's size as the source writes it, one string per axis with its unit (`84 in`); Core reads the lengths.
public struct FeedDimensionsText: Codable, Sendable, Equatable {
    public var width: String?
    public var depth: String?
    public var height: String?

    public init(width: String? = nil, depth: String? = nil, height: String? = nil) {
        self.width = width
        self.depth = depth
        self.height = height
    }

    public var isEmpty: Bool { width == nil && depth == nil && height == nil }
}

/// A variant: one value picked per option, with whatever of its own the source gives. Stored, not read (decision 910).
public struct CatalogVariant: Codable, Sendable, Equatable {
    /// Option name to the chosen value.
    public var choices: [String: String]
    public var identifiers: [CatalogIdentifier]
    public var offers: [CatalogOffer]
    public var photos: [CatalogMedia]
    public var dimensions: FeedDimensionsText?

    public init(
        choices: [String: String], identifiers: [CatalogIdentifier] = [], offers: [CatalogOffer] = [],
        photos: [CatalogMedia] = [], dimensions: FeedDimensionsText? = nil
    ) {
        self.choices = choices
        self.identifiers = identifiers
        self.offers = offers
        self.photos = photos
        self.dimensions = dimensions
    }

    private enum CodingKeys: String, CodingKey {
        case choices, identifiers, offers, photos, dimensions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        choices = try container.decode([String: String].self, forKey: .choices)
        identifiers = try container.decodeIfPresent([CatalogIdentifier].self, forKey: .identifiers) ?? []
        offers = try container.decodeIfPresent([CatalogOffer].self, forKey: .offers) ?? []
        photos = try container.decodeIfPresent([CatalogMedia].self, forKey: .photos) ?? []
        dimensions = try container.decodeIfPresent(FeedDimensionsText.self, forKey: .dimensions)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(choices, forKey: .choices)
        if !identifiers.isEmpty { try container.encode(identifiers, forKey: .identifiers) }
        if !offers.isEmpty { try container.encode(offers, forKey: .offers) }
        if !photos.isEmpty { try container.encode(photos, forKey: .photos) }
        try container.encodeIfPresent(dimensions, forKey: .dimensions)
    }
}

/// One product line of a catalog file (decision 910). Required: `source`, `itemID`, `name` and `pageURL`; a missing
/// field is never guessed. The index reads the base record; variants, options and models are validated and stored.
public struct CatalogProduct: Codable, Sendable, Equatable {
    public var source: String
    public var itemID: String
    public var name: String
    public var pageURL: String
    /// An address the owner may open instead of `pageURL`, such as a network's tracking link (decision 946). It is
    /// never the product's identity and never fetched.
    public var affiliateURL: String?
    public var identifiers: [CatalogIdentifier]
    public var maker: String?
    /// The category path as written.
    public var category: String?
    public var description: String?
    public var dimensions: FeedDimensionsText?
    public var offers: [CatalogOffer]
    public var photos: [CatalogMedia]
    public var models: [CatalogMedia]
    public var options: [CatalogOption]
    public var variants: [CatalogVariant]
    /// The source's own style, material and color fields, verbatim.
    public var evidence: [String: String]
    /// A namespaced bag the host stores and never reads.
    public var extra: [String: String]

    /// The keys a product line may hold besides `type`; the reader refuses a line with any other.
    public static let knownKeys: Set<String> = [
        "source", "itemID", "name", "pageURL", "affiliateURL", "identifiers", "maker", "category", "description",
        "dimensions",
        "offers", "photos", "models", "options", "variants", "evidence", "extra",
    ]

    public init(
        source: String, itemID: String, name: String, pageURL: String, identifiers: [CatalogIdentifier] = [],
        maker: String? = nil, category: String? = nil, description: String? = nil,
        dimensions: FeedDimensionsText? = nil, offers: [CatalogOffer] = [], photos: [CatalogMedia] = [],
        models: [CatalogMedia] = [], options: [CatalogOption] = [], variants: [CatalogVariant] = [],
        evidence: [String: String] = [:], extra: [String: String] = [:], affiliateURL: String? = nil
    ) {
        self.affiliateURL = affiliateURL
        self.source = source
        self.itemID = itemID
        self.name = name
        self.pageURL = pageURL
        self.identifiers = identifiers
        self.maker = maker
        self.category = category
        self.description = description
        self.dimensions = dimensions
        self.offers = offers
        self.photos = photos
        self.models = models
        self.options = options
        self.variants = variants
        self.evidence = evidence
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case source, itemID, name, pageURL, affiliateURL, identifiers, maker, category, description, dimensions, offers,
            photos
        case models, options, variants, evidence, extra
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(String.self, forKey: .source)
        itemID = try container.decode(String.self, forKey: .itemID)
        name = try container.decode(String.self, forKey: .name)
        pageURL = try container.decode(String.self, forKey: .pageURL)
        affiliateURL = try container.decodeIfPresent(String.self, forKey: .affiliateURL)
        identifiers = try container.decodeIfPresent([CatalogIdentifier].self, forKey: .identifiers) ?? []
        maker = try container.decodeIfPresent(String.self, forKey: .maker)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        dimensions = try container.decodeIfPresent(FeedDimensionsText.self, forKey: .dimensions)
        offers = try container.decodeIfPresent([CatalogOffer].self, forKey: .offers) ?? []
        photos = try container.decodeIfPresent([CatalogMedia].self, forKey: .photos) ?? []
        models = try container.decodeIfPresent([CatalogMedia].self, forKey: .models) ?? []
        options = try container.decodeIfPresent([CatalogOption].self, forKey: .options) ?? []
        variants = try container.decodeIfPresent([CatalogVariant].self, forKey: .variants) ?? []
        evidence = try container.decodeIfPresent([String: String].self, forKey: .evidence) ?? [:]
        extra = try container.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(itemID, forKey: .itemID)
        try container.encode(name, forKey: .name)
        try container.encode(pageURL, forKey: .pageURL)
        try container.encodeIfPresent(affiliateURL, forKey: .affiliateURL)
        if !identifiers.isEmpty { try container.encode(identifiers, forKey: .identifiers) }
        try container.encodeIfPresent(maker, forKey: .maker)
        try container.encodeIfPresent(category, forKey: .category)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(dimensions, forKey: .dimensions)
        if !offers.isEmpty { try container.encode(offers, forKey: .offers) }
        if !photos.isEmpty { try container.encode(photos, forKey: .photos) }
        if !models.isEmpty { try container.encode(models, forKey: .models) }
        if !options.isEmpty { try container.encode(options, forKey: .options) }
        if !variants.isEmpty { try container.encode(variants, forKey: .variants) }
        if !evidence.isEmpty { try container.encode(evidence, forKey: .evidence) }
        if !extra.isEmpty { try container.encode(extra, forKey: .extra) }
    }
}

/// One line of a catalog file, `{"type": "<case>", …fields}`: the header, a product or a delete (decision 910).
public enum CatalogLine: Codable, Sendable, Equatable {
    case header(CatalogHeader)
    case product(CatalogProduct)
    case delete(source: String, itemID: String)

    enum Tag: String, Codable, CaseIterable {
        case header, product, delete
    }

    private enum CodingKeys: String, CodingKey {
        case type, source, itemID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .header: self = .header(try CatalogHeader(from: decoder))
        case .product: self = .product(try CatalogProduct(from: decoder))
        case .delete:
            self = .delete(
                source: try container.decode(String.self, forKey: .source),
                itemID: try container.decode(String.self, forKey: .itemID))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .header(let header):
            try container.encode(Tag.header, forKey: .type)
            try header.encode(to: encoder)
        case .product(let product):
            try container.encode(Tag.product, forKey: .type)
            try product.encode(to: encoder)
        case .delete(let source, let itemID):
            try container.encode(Tag.delete, forKey: .type)
            try container.encode(source, forKey: .source)
            try container.encode(itemID, forKey: .itemID)
        }
    }
}
