#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization
    import WebKit

    /// Reads a product page in a WebKit view that is in no window (decision 433). A fresh, non-persistent data store
    /// per load; no new windows, no downloads, no permissions, media only on a gesture; `http` and `https` only (and
    /// `file` under `.offline`). The page's scripts run; the reading script runs in its own content world. The
    /// navigation must finish within 30 s; then the page is read every second, after one scroll to the bottom and back,
    /// until it holds a JSON-LD `Product` or its text is unchanged across two reads, for at most 15 s; the whole load is
    /// capped at 45 s. Under `.offline` a content rule blocks every `http` and `https` request, so a test reads a
    /// made-up page from disk and reaches nothing.
    public final class OffscreenPageLoader: ProductPageLoading, Sendable {
        public enum Policy: Sendable {
            /// The app's and the CLI's: web addresses only.
            case live
            /// Tests': `file` URLs only, every network request blocked.
            case offline
        }

        /// The load's limits; tests shorten them.
        struct Timing: Sendable {
            var navigation: Duration = .seconds(30)
            var settle: Duration = .seconds(15)
            var total: Duration = .seconds(45)
            var interval: Duration = .seconds(1)
        }

        let policy: Policy
        let timing: Timing
        /// Under `.offline`, handed the page's `window.__madeUpBeacon` after the read: tests' proof that requests are
        /// blocked.
        let onDebugBeacon: (@Sendable (String) -> Void)?

        public init(policy: Policy) {
            self.policy = policy
            timing = Timing()
            onDebugBeacon = nil
        }

        init(policy: Policy, timing: Timing = Timing(), onDebugBeacon: (@Sendable (String) -> Void)? = nil) {
            self.policy = policy
            self.timing = timing
            self.onDebugBeacon = onDebugBeacon
        }

        /// The app's and the CLI's loader.
        public static var live: OffscreenPageLoader { OffscreenPageLoader(policy: .live) }

        public func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void)
            async throws(PageLoadError) -> ProductPage
        {
            let scheme = url.scheme?.lowercased() ?? ""
            switch policy {
            case .live:
                guard ["http", "https"].contains(scheme), url.host != nil else { throw .notAWebAddress }
            case .offline:
                guard scheme == "file" else { throw .notAWebAddress }
            }
            let policy = policy
            let timing = timing
            let onDebugBeacon = onDebugBeacon
            // The session runs on the main actor; the total limit and this task's cancellation both cancel it, which
            // ends its navigation and reads and tears the view down.
            let session = Task { @MainActor in
                await PageSession(policy: policy, timing: timing)
                    .run(url, progress: progress, onDebugBeacon: onDebugBeacon)
            }
            let timedOut = Mutex(false)
            let limit = Task {
                try? await Task.sleep(for: timing.total)
                guard !Task.isCancelled else { return }
                timedOut.withLock { $0 = true }
                session.cancel()
            }
            let result = await withTaskCancellationHandler {
                await session.value
            } onCancel: {
                session.cancel()
            }
            limit.cancel()
            if timedOut.withLock({ $0 }) { throw .timedOut }
            if Task.isCancelled { throw .canceled }
            let page = try result.get()
            // A bot wall that answers 200 and shows its own page in place of the product (decision 450).
            if let refusal = page.refusal { throw refusal }
            return page
        }
    }

    /// One load: the web view, its delegate and the reads, on the main actor; torn down when the load ends or is
    /// canceled.
    @MainActor
    final class PageSession: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let policy: OffscreenPageLoader.Policy
        private let timing: OffscreenPageLoader.Timing
        private var webView: WKWebView?
        private var navigation: CheckedContinuation<PageLoadError?, Never>?
        private var blockedStatus: Int?
        private var site = "The site"

        init(policy: OffscreenPageLoader.Policy, timing: OffscreenPageLoader.Timing) {
            self.policy = policy
            self.timing = timing
        }

        func run(
            _ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void,
            onDebugBeacon: (@Sendable (String) -> Void)?
        ) async -> Result<ProductPage, PageLoadError> {
            defer { tearDown() }
            site = ProductPage.site(of: url.absoluteString)
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.applicationNameForUserAgent = BrowserIdentity.applicationName
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            if policy == .offline {
                guard let rules = await OffscreenRules.blockEveryRequest() else {
                    return .failure(.unreachable("the offline rule list did not compile"))
                }
                configuration.userContentController.add(rules)
            }
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 2000), configuration: configuration)
            view.navigationDelegate = self
            view.uiDelegate = self
            webView = view
            progress(.loading)
            let navigationResult: PageLoadError? = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    navigation = continuation
                    switch policy {
                    case .live: view.load(URLRequest(url: url, timeoutInterval: 30))
                    case .offline: view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                    }
                    Task { @MainActor [weak self, timing] in
                        try? await Task.sleep(for: timing.navigation)
                        self?.finishNavigation(.timedOut)
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.finishNavigation(.canceled) }
            }
            if let navigationResult { return .failure(navigationResult) }
            if Task.isCancelled { return .failure(.canceled) }
            progress(.settling)
            _ = try? await view.evaluateJavaScript("window.scrollTo(0, document.body ? document.body.scrollHeight : 0)")
            try? await Task.sleep(for: .milliseconds(200))
            _ = try? await view.evaluateJavaScript("window.scrollTo(0, 0)")
            let clock = ContinuousClock()
            let deadline = clock.now + timing.settle
            var last: ProductPage?
            var previousText: String?
            while !Task.isCancelled {
                if let page = await read(view) {
                    last = page
                    let hasProduct = page.jsonLD.contains { $0.contains("\"Product\"") }
                    if hasProduct || page.visibleText == previousText { break }
                    previousText = page.visibleText
                }
                if clock.now >= deadline { break }
                try? await Task.sleep(for: timing.interval)
            }
            if Task.isCancelled { return .failure(.canceled) }
            progress(.reading)
            if let onDebugBeacon, let beacon = await pageDebugBeacon() { onDebugBeacon(beacon) }
            guard let last else { return .failure(.unreachable("the page could not be read")) }
            return .success(last)
        }

        /// The page read once by `ExtractProductPage.js`, in its own content world.
        private func read(_ view: WKWebView) async -> ProductPage? {
            guard let script = OffscreenRules.extractionScript else { return nil }
            let value = try? await view.callAsyncJavaScript(
                script, arguments: [:], in: nil, contentWorld: .defaultClient)
            guard let json = value as? String, let data = json.data(using: .utf8),
                let page = try? JSONDecoder().decode(ProductPage.self, from: data)
            else { return nil }
            return ProductPage(
                finalURL: page.finalURL, canonicalURL: page.canonicalURL, title: page.title, jsonLD: page.jsonLD,
                microdata: page.microdata, arLinks: page.arLinks, modelViewers: page.modelViewers,
                images: page.images, openGraphImages: page.openGraphImages, visibleText: page.visibleText,
                detailsText: page.detailsText)
        }

        /// The page's own `window.__madeUpBeacon`, read only under `.offline`: tests' proof that requests are blocked.
        func pageDebugBeacon() async -> String? {
            guard policy == .offline, let webView else { return nil }
            return try? await webView.evaluateJavaScript(
                "String(window.__madeUpBeacon || '')", in: nil, contentWorld: .page) as? String
        }

        private func finishNavigation(_ error: PageLoadError?) {
            guard let continuation = navigation else { return }
            navigation = nil
            if error != nil { webView?.stopLoading() }
            continuation.resume(returning: error)
        }

        private func tearDown() {
            finishNavigation(.canceled)
            webView?.stopLoading()
            webView?.navigationDelegate = nil
            webView?.uiDelegate = nil
            webView = nil
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let blockedStatus {
                finishNavigation(.blocked(site: site, status: blockedStatus))
            } else {
                finishNavigation(nil)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            finishNavigation(
                blockedStatus.map { .blocked(site: site, status: $0) } ?? .unreachable(error.localizedDescription))
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
        ) {
            finishNavigation(
                blockedStatus.map { .blocked(site: site, status: $0) } ?? .unreachable(error.localizedDescription))
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
            -> WKNavigationActionPolicy
        {
            guard navigationAction.targetFrame != nil else { return .cancel }
            if navigationAction.shouldPerformDownload { return .cancel }
            let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
            switch policy {
            case .live: return ["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
            case .offline: return ["file", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async
            -> WKNavigationResponsePolicy
        {
            if navigationResponse.isForMainFrame, let response = navigationResponse.response as? HTTPURLResponse,
                [401, 403, 429].contains(response.statusCode)
            {
                blockedStatus = response.statusCode
            }
            return navigationResponse.canShowMIMEType ? .allow : .cancel
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            finishNavigation(.unreachable("the page's process ended"))
        }

        // MARK: WKUIDelegate

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }

        func webView(
            _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType
        ) async -> WKPermissionDecision {
            .deny
        }

        func webView(
            _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo
        ) async {}

        func webView(
            _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo
        ) async -> Bool {
            false
        }
    }

    /// The offline rule list and the reading script, loaded once.
    @MainActor
    enum OffscreenRules {
        private static var compiled: WKContentRuleList?

        static func blockEveryRequest() async -> WKContentRuleList? {
            if let compiled { return compiled }
            let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
            let list = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "DrawingRoomOffline", encodedContentRuleList: rules)
            compiled = list
            return list
        }

        static let extractionScript: String? = Bundle.module.url(
            forResource: "ExtractProductPage", withExtension: "js"
        ).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
#endif
