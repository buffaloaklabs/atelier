import Foundation

/// Where a piece imported from a suggestion came from (decision 953): the catalog source that listed it and the terms
/// and dates that listing carried. The source's terms may later change or the plugin go; the piece keeps this record.
/// No rule, score, solver, plan or prompt reads it.
public struct SuggestionOrigin: Codable, Sendable, Equatable {
    /// The longest `termsVersion` taken.
    public static let maximumTermsVersionLength = 80

    /// The source's ID, as `CatalogHeader.isValidSource` reads it.
    public var source: String
    /// The version of the terms the listing was fetched under, when its file gave one.
    public var termsVersion: String?
    /// When the host fetched the listing, when it recorded it.
    public var fetchedAt: Date?
    /// When the listing's terms ended its life, when they set a limit.
    public var expiresAt: Date?
    /// The source's own ID of the entry the suggestion was made from: for a product sold in several sizes, the size
    /// chosen (decision 1142). `nil` in an origin recorded before it.
    public var itemID: String?
    /// The size the suggestion was made at, in meters, as the index read it: the chosen size of a product sold in
    /// several (decision 1142). A record only: nothing measures by it, and the piece's own size is what the owner
    /// confirmed. `nil` when the suggestion's size was unknown, and in an origin recorded before it.
    public var width: Double?
    public var depth: Double?
    public var height: Double?

    public init(
        source: String, termsVersion: String? = nil, fetchedAt: Date? = nil, expiresAt: Date? = nil,
        itemID: String? = nil, width: Double? = nil, depth: Double? = nil, height: Double? = nil
    ) {
        self.source = source
        self.termsVersion = termsVersion
        self.fetchedAt = fetchedAt
        self.expiresAt = expiresAt
        self.itemID = itemID
        self.width = width
        self.depth = depth
        self.height = height
    }

    /// The longest `itemID` taken.
    public static let maximumItemIDLength = 200

    /// Whether this origin records anything version 6 of the piece catalog added: the entry or the size (decision
    /// 1142).
    public var hasEntryOrSize: Bool { itemID != nil || width != nil || depth != nil || height != nil }

    /// Adds what is wrong with this origin to `issues`, each with a JSON Pointer path under `path`.
    func check(at path: String, into issues: inout IssueList) {
        if !CatalogHeader.isValidSource(source) {
            issues.add("\(path)/source", "is '\(source)', not 1 to 40 characters of a to z, 0 to 9 and '-'")
        }
        if let termsVersion, termsVersion.isEmpty || termsVersion.count > Self.maximumTermsVersionLength {
            issues.add(
                "\(path)/termsVersion",
                "has \(termsVersion.count) characters; it may have 1 to \(Self.maximumTermsVersionLength)")
        }
        if let itemID, itemID.isEmpty || itemID.count > Self.maximumItemIDLength {
            issues.add(
                "\(path)/itemID", "has \(itemID.count) characters; it may have 1 to \(Self.maximumItemIDLength)")
        }
        for (key, value) in [("width", width), ("depth", depth), ("height", height)] {
            if let value, !(value.isFinite && value > 0) {
                issues.add("\(path)/\(key)", "is \(value), not a length above zero")
            }
        }
    }
}
