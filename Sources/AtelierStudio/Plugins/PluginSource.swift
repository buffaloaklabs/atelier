import AtelierCore
import Foundation

/// A catalog file's source (decisions 910 and 912): any folder under `suggestions/sources/` whose newest
/// `.catalog.jsonl` has a header naming that folder. Its terms are the header's, and nothing else's.
public struct PluginSource: SuggestionSource {
    /// The suffix of a catalog file's name: `<date>.catalog.jsonl`.
    public static let fileSuffix = ".catalog.jsonl"

    public let id: String
    public let terms: SuggestionSourceTerms
    public var fileExtensions: [String] { ["jsonl"] }

    /// A source with the header's terms, and with the owner's `tightenings` applied when the source is an installed
    /// plugin (decision 915), so a tightening made after the last run takes effect at once.
    public init(id: String, header: CatalogHeader, tightenings: TermsTightenings? = nil) {
        self.id = id
        let stated = SuggestionSourceTerms(header.terms, termsVersion: header.termsVersion)
        self.terms = tightenings?.applied(to: stated) ?? stated
    }

    /// The records of a catalog file, every one forced to this source; the file's problems are the reader's.
    public func read(_ data: Data) -> FeedReadResult {
        let result = CatalogReader.read(data, expectedSource: id)
        return FeedReadResult(records: result.products.map(FeedRecord.init), problems: result.problems)
    }
}
