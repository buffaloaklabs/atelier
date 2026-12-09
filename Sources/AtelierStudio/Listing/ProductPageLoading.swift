import Foundation

/// Loads a product page and reads it into a `ProductPage` (decision 433). The app and the CLI pass the offscreen
/// WebKit loader (`AtelierListing`); tests pass a stand-in or that loader under its offline policy, so no test loads a
/// real page (`noTestLoadsARealPage`).
public protocol ProductPageLoading: Sendable {
    func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
}

/// Where a page load stands, for the sheet's progress line.
public enum PageLoadProgress: Sendable, Equatable {
    case loading
    case settling
    case reading
}

/// Why a page gave nothing to read.
public enum PageLoadError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreachable(String)
    /// The site answered 401, 403 or 429: a bot wall or a login.
    case blocked(status: Int)
    case timedOut
    case canceled
    case notAWebAddress

    public var description: String {
        switch self {
        case .unreachable(let reason): "The page did not load: \(reason)"
        case .blocked(let status): "The site refused to show the page to Drawing Room (HTTP \(status))."
        case .timedOut: "The page did not finish loading in time."
        case .canceled: "Reading the page was canceled."
        case .notAWebAddress: "That is not a web address starting http:// or https://."
        }
    }
}

/// A loader that returns one page, or fails, whatever the URL: for tests and screenshots.
public struct StandInPageLoader: ProductPageLoading {
    public var result: Result<ProductPage, PageLoadError>

    public init(result: Result<ProductPage, PageLoadError>) {
        self.result = result
    }

    public func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
    {
        progress(.loading)
        progress(.reading)
        return try result.get()
    }
}
