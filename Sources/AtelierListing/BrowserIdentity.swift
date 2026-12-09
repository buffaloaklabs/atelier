#if os(macOS)
    import Foundation

    /// How Drawing Room's page loader and downloads name themselves: WebKit's own user agent with a Safari version
    /// appended, and nothing about the owner (decision 433).
    public enum BrowserIdentity {
        /// Appended to WebKit's agent by `WKWebViewConfiguration.applicationNameForUserAgent`.
        public static let applicationName = "Version/27.0 Safari/605.1.15"
        /// The agent the HTTP downloads send, as a Mac's Safari does.
        public static let userAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) \(applicationName)"
    }
#endif
