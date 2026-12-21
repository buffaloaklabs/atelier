import Foundation

/// A page read elsewhere, in Safari through Send to Drawing Room: returned as it is, the network never reached
/// (decision 506). `ListingJob.read` checks it for a refusal and a product just as it does a page the hidden view read.
/// The page is read from its waiting file when the job asks for it, off the main actor (decision 509).
public struct SnapshotPageLoader: ProductPageLoading {
    private let read: @Sendable () async throws(PageLoadError) -> ProductPage

    public var isCapturedPage: Bool { true }

    /// A loader that returns `page`.
    public init(page: ProductPage) {
        self.read = { page }
    }

    /// A loader that reads its page with `read` when the job asks for it.
    public init(read: @escaping @Sendable () async throws(PageLoadError) -> ProductPage) {
        self.read = read
    }

    /// Reports `.reading` and returns the page, whatever the URL.
    public func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
    {
        progress(.reading)
        return try await read()
    }
}
