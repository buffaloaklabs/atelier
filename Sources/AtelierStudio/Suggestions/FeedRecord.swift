import AtelierCore
import Foundation

/// A feed's size fields as written, one per axis (`84 in`, `213 cm`); the source's reader says which column is which
/// axis, and Core reads the lengths (decision 868).
public struct FeedDimensions: Codable, Sendable, Equatable {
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

/// One product as a source lists it (the suggestions design, 5.1): its fields kept as written, evidence only. Nothing
/// here is trusted for a piece; the page an import reads is.
public struct FeedRecord: Codable, Sendable, Equatable {
    /// The source's name, `[a-z0-9-]`: `made-up` for the made-up feed.
    public var source: String
    /// The source's own ID for the product.
    public var itemID: String
    public var identifiers: [ProductIdentifier]
    public var name: String
    public var maker: String?
    /// The source's category path as written, `Furniture > Living Room > Sofas`.
    public var category: String?
    public var dimensionFields: FeedDimensions
    /// The source's description, whose lettered dimension phrases Core reads when the fields give no size.
    public var description: String
    public var price: Money?
    public var pageURL: String
    /// A web address the owner may open in place of `pageURL` (decision 946); `nil` when none or not http or https.
    public var affiliateURL: String?
    public var photoURLs: [String]
    /// The source's own style, material and color fields, verbatim.
    public var evidence: [String: String]

    public init(
        source: String, itemID: String, identifiers: [ProductIdentifier], name: String, maker: String?,
        category: String?, dimensionFields: FeedDimensions, description: String, price: Money?, pageURL: String,
        photoURLs: [String], evidence: [String: String], affiliateURL: String? = nil
    ) {
        self.affiliateURL = affiliateURL
        self.source = source
        self.itemID = itemID
        self.identifiers = identifiers
        self.name = name
        self.maker = maker
        self.category = category
        self.dimensionFields = dimensionFields
        self.description = description
        self.price = price
        self.pageURL = pageURL
        self.photoURLs = photoURLs
        self.evidence = evidence
    }
}

/// What a feed's reader made of a file: its records, and each row it skipped, with why.
public struct FeedReadResult: Sendable, Equatable {
    public var records: [FeedRecord]
    public var problems: [String]

    public init(records: [FeedRecord], problems: [String]) {
        self.records = records
        self.problems = problems
    }
}
