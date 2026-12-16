import Foundation

/// The limits no manifest may raise, and the defaults a manifest that names none takes (decisions 915 and 916). The
/// host enforces them; a manifest that asks for more is refused at install.
public enum PluginCeilings {
    /// The most requests a second a plugin may make.
    public static let requestsPerSecond = 10.0
    /// The most bytes one response may hold.
    public static let maxBytes: Int64 = 1_000_000_000
    /// The longest a request may take, in seconds.
    public static let timeoutSeconds = 30.0
    /// The largest JSON or XML response that is parsed into a tree, apart from `maxBytes` (decision 948).
    public static let maxDocumentBytes: Int64 = 64 * 1024 * 1024
    /// The most records one run may read.
    public static let maxRecords = 1_000_000

    /// The most pages a feed's pagination may read.
    public static let maxFeedPages = 1_000
    /// The most requests a page crawl may make, sitemaps included.
    public static let maxCrawledPages = 2_000
    /// The longest a run may take, in seconds, across all its requests.
    public static let maxRunSeconds = 3_600.0

    public static let defaultRequestsPerSecond = 1.0
    public static let defaultMaxBytes: Int64 = 200_000_000
    public static let defaultMaxRecords = 50_000
    public static let defaultTimeoutSeconds = 30.0

    /// A pattern is matched against at most this many characters of a cell.
    public static let patternInputLimit = 1_000
    /// The longest a pattern may be.
    public static let patternLength = 200
    /// The most redirects one request may follow.
    public static let maximumRedirects = 5
}
