import AtelierCore
import Foundation

/// What a source's terms allow, kept as data on the source rather than as code paths (decision 874), so a source's
/// reader can become a catalog plugin later without the index, normalization or matching learning its format.
public struct SuggestionSourceTerms: Codable, Sendable, Equatable {
    /// Whether its products may be kept in `products.json` between passes; a source that may not is never indexed.
    public var mayStoreProducts: Bool
    /// Whether a judged photo may be kept under `photos/`; otherwise it is deleted once judged.
    public var mayKeepPhotos: Bool
    /// Whether its products may be shown in the studio; otherwise only the CLI lists them.
    public var mayShowInApp: Bool
    /// How many days a pass's prices and listings stay fresh; `nil` when the terms set no limit.
    public var refreshDays: Int?
    /// Whether its models may be kept (decision 912).
    public var mayKeepModels: Bool
    /// How many days the source allows before a product it dropped must be gone; `nil` when it sets no deadline.
    public var removalDeadlineDays: Int?
    /// How its data may be fetched: `none`, the owner's pages only; `feed`, its published feed; `allowed`, a crawl.
    public var automatedAccess: CatalogTerms.AutomatedAccess
    /// The words the source requires near its products; `nil` when it requires none.
    public var attribution: String?
    /// The version of the terms these are, when a catalog file's header gave one.
    public var termsVersion: String?

    public init(
        mayStoreProducts: Bool, mayKeepPhotos: Bool, mayShowInApp: Bool, refreshDays: Int?,
        mayKeepModels: Bool = false, removalDeadlineDays: Int? = nil,
        automatedAccess: CatalogTerms.AutomatedAccess = .feed, attribution: String? = nil,
        termsVersion: String? = nil
    ) {
        self.mayStoreProducts = mayStoreProducts
        self.mayKeepPhotos = mayKeepPhotos
        self.mayShowInApp = mayShowInApp
        self.refreshDays = refreshDays
        self.mayKeepModels = mayKeepModels
        self.removalDeadlineDays = removalDeadlineDays
        self.automatedAccess = automatedAccess
        self.attribution = attribution
        self.termsVersion = termsVersion
    }
}

extension SuggestionSourceTerms {
    /// The terms in words: "products kept, photos kept, shown in the app, no refresh limit".
    public var words: String {
        let accessWords: String? =
            switch automatedAccess {
            case .none: "automated access not allowed"
            case .feed: nil
            case .allowed: "crawling allowed"
            }
        return [
            mayStoreProducts ? "products kept" : "products not kept",
            mayKeepPhotos ? "photos kept" : "photos deleted once judged",
            mayShowInApp ? "shown in the app" : "not shown in the app",
            refreshDays.map { "refreshed within \($0) \($0 == 1 ? "day" : "days")" } ?? "no refresh limit",
        ]
        .appending(mayKeepModels ? nil : "models not kept")
        .appending(removalDeadlineDays.map { "removed within \($0) \($0 == 1 ? "day" : "days") of being dropped" })
        .appending(accessWords)
        .appending(attribution == nil ? nil : "attribution required")
        .joined(separator: ", ")
    }

    /// Whether a pass started at `lastRead` is older than the terms allow at `now`.
    public func isStale(lastRead: Date, now: Date) -> Bool {
        guard let refreshDays else { return false }
        return now.timeIntervalSince(lastRead) > Double(refreshDays) * 86_400
    }
}

/// A source of products: its files turned into `FeedRecord`s, the one shape everything downstream reads, and its
/// terms (decision 874). Nothing after `read(_:)` knows the source's format.
public protocol SuggestionSource: Sendable {
    /// The source's ID, the folder its files sit in (`suggestions/sources/<id>/`) and the prefix of its products' IDs.
    var id: String { get }
    /// The extensions of the files it reads, newest first by modification date.
    var fileExtensions: [String] { get }
    var terms: SuggestionSourceTerms { get }
    /// The records of one file, with the rows that did not read named.
    func read(_ data: Data) -> FeedReadResult
}

/// The made-up feed as a source (decision 867): everything allowed, since nothing in it is real.
public struct MadeUpFeedSource: SuggestionSource {
    public init() {}

    public var id: String { MadeUpFeedReader.source }
    public var fileExtensions: [String] { ["csv"] }
    public var terms: SuggestionSourceTerms {
        SuggestionSourceTerms(
            mayStoreProducts: true, mayKeepPhotos: true, mayShowInApp: true, refreshDays: nil, mayKeepModels: true)
    }

    public func read(_ data: Data) -> FeedReadResult { MadeUpFeedReader.read(data) }
}

/// The sources this build has a reader for.
public enum SuggestionSources {
    public static let all: [any SuggestionSource] = [MadeUpFeedSource()]

    public static func source(id: String) -> (any SuggestionSource)? {
        all.first { $0.id == id }
    }

    /// The products the studio may show: those with a source this build reads whose terms allow showing them in
    /// the app (decision 874).
    public static func showableInApp(_ products: [SuggestionProduct]) -> [SuggestionProduct] {
        products.filter { product in
            product.sources.contains { source(id: $0.source)?.terms.mayShowInApp == true }
        }
    }
}

extension Array where Element == String {
    fileprivate func appending(_ word: String?) -> [String] { word.map { self + [$0] } ?? self }
}
