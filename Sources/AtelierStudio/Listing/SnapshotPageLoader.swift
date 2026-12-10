import Foundation

/// A page read elsewhere, in Safari through Send to Drawing Room: returned as it is, the network never reached
/// (decision 506). `ListingJob.read` checks it for a refusal and a product just as it does a page the hidden view read.
public struct SnapshotPageLoader: ProductPageLoading {
    public var page: ProductPage

    public init(page: ProductPage) {
        self.page = page
    }

    /// Reports `.reading` and returns `page`, whatever the URL.
    public func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
    {
        progress(.reading)
        return page
    }
}
