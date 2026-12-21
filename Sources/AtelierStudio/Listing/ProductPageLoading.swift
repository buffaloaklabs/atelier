import Foundation

/// Loads a product page and reads it into a `ProductPage` (decision 433). The app and the CLI pass the offscreen
/// WebKit loader (`AtelierListing`); tests pass a stand-in or that loader under its offline policy, so no test loads a
/// real page (`noTestLoadsARealPage`).
public protocol ProductPageLoading: Sendable {
    func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
    /// Whether the page was captured elsewhere, in Safari through Send to Drawing Room, and not loaded by the hidden
    /// view (decision 1397).
    var isCapturedPage: Bool { get }
}

extension ProductPageLoading {
    public var isCapturedPage: Bool { false }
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
    /// The site answered 401, 403 or 429, or showed a refusal page in place of the product (decision 450): a bot wall
    /// or a login. `site` is its host without `www.`; `status` is `nil` for a refusal page.
    case blocked(site: String, status: Int?)
    case timedOut
    case canceled
    case notAWebAddress

    public var description: String {
        switch self {
        case .unreachable(let reason): "The page did not load: \(reason)"
        case .blocked(let site, let status):
            "\(site) refused to show the page to Drawing Room\(status.map { " (HTTP \($0))" } ?? "")."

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
