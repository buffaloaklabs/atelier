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

    public init(source: String, termsVersion: String? = nil, fetchedAt: Date? = nil, expiresAt: Date? = nil) {
        self.source = source
        self.termsVersion = termsVersion
        self.fetchedAt = fetchedAt
        self.expiresAt = expiresAt
    }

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
    }
}
