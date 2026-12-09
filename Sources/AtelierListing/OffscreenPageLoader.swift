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
    /// capped at 45 s, raced so that a page whose script never yields still ends on time (decision 456). Under
    /// `.offline` a content rule blocks every `http`, `https`, `ws` and `wss` request, so a test reads a made-up page
    /// from disk and reaches no server.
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
            // The session runs on the main actor and is raced against the total limit and this task's cancellation:
            // whichever ends first answers, and the session is never awaited after the limit, since a page whose
            // script never yields holds a WebKit call open. Abandoning it ends every call it waits on and drops the
            // view, which ends the page's process (decision 456).
            let session = await PageSession(policy: policy, timing: timing)
            let race = FirstResult<Result<ProductPage, PageLoadError>>()
            let running = Task { @MainActor in
                race.finish(with: await session.run(url, progress: progress, onDebugBeacon: onDebugBeacon))
            }
            let limit = Task {
                try? await Task.sleep(for: timing.total)
                guard !Task.isCancelled else { return }
                race.finish(with: .failure(.timedOut))
            }
            let result = await withTaskCancellationHandler {
                await race.value()
            } onCancel: {
                race.finish(with: .failure(.canceled))
            }
            limit.cancel()
            running.cancel()
            if case .failure(let error) = result, error == .timedOut || error == .canceled {
                await session.abandon(error)
            }
            let page = try result.get()
            // A bot wall that answers 200 and shows its own page in place of the product (decision 450).
            if let refusal = page.refusal { throw refusal }
            return page
        }
    }

    /// The first of several answers, awaited once: later answers are dropped.
    final class FirstResult<Value: Sendable>: Sendable {
        private enum State {
            case waiting(CheckedContinuation<Value, Never>?)
            case done(Value)
        }

        private let state = Mutex<State>(.waiting(nil))

        func finish(with value: Value) {
            let continuation: CheckedContinuation<Value, Never>? = state.withLock { state in
                guard case .waiting(let waiting) = state else { return nil }
                state = .done(value)
                return waiting
            }
            continuation?.resume(returning: value)
        }

        func value() async -> Value {
            await withCheckedContinuation { continuation in
                let ready: Value? = state.withLock { state in
                    switch state {
                    case .done(let value): return value
                    case .waiting:
                        state = .waiting(continuation)
                        return nil
                    }
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }

    /// One load: the web view, its delegate and the reads, on the main actor; torn down when the load ends or is
    /// abandoned.
    @MainActor
    final class PageSession: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let policy: OffscreenPageLoader.Policy
        private let timing: OffscreenPageLoader.Timing
        private var webView: WKWebView?
        private var navigation: CheckedContinuation<PageLoadError?, Never>?
        private var blockedStatus: Int?
        private var site = "The site"
        /// Every WebKit call waited on, so abandoning the session ends them all.
        private var calls: [UUID: CheckedContinuation<String?, Never>] = [:]
        private var abandoned = false
        /// The web views alive in every session: tests' proof that an abandoned session drops its view.
        static var liveViews = 0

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
            guard !abandoned else { return .failure(.canceled) }
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 2000), configuration: configuration)
            view.navigationDelegate = self
            view.uiDelegate = self
            webView = view
            Self.liveViews += 1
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
            if Task.isCancelled || abandoned { return .failure(.canceled) }
            progress(.settling)
            _ = await evaluate("window.scrollTo(0, document.body ? document.body.scrollHeight : 0)", in: .page)
            try? await Task.sleep(for: .milliseconds(200))
            _ = await evaluate("window.scrollTo(0, 0)", in: .page)
            let clock = ContinuousClock()
            let deadline = clock.now + timing.settle
            var last: ProductPage?
            var previousText: String?
            while !Task.isCancelled && !abandoned {
                if let page = await read() {
                    last = page
                    let hasProduct = page.jsonLD.contains { $0.contains("\"Product\"") }
                    if hasProduct || page.visibleText == previousText { break }
                    previousText = page.visibleText
                }
                if clock.now >= deadline { break }
                try? await Task.sleep(for: timing.interval)
            }
            if Task.isCancelled || abandoned { return .failure(.canceled) }
            progress(.reading)
            if let onDebugBeacon, let beacon = await pageDebugBeacon() { onDebugBeacon(beacon) }
            guard let last else { return .failure(.unreachable("the page could not be read")) }
            return .success(last)
        }

        /// Ends the session where it stands: every WebKit call waited on answers `nil`, the navigation ends with
        /// `error`, and the view is dropped, which ends the page's process (decision 456).
        func abandon(_ error: PageLoadError) {
            abandoned = true
            finishNavigation(error)
            let waiting = calls.values
            calls = [:]
            for call in waiting { call.resume(returning: nil) }
            tearDown()
        }

        /// A WebKit call through its completion handler, so `abandon` can end the wait: its value as a string, `nil` on
        /// an error, another kind of value, or once abandoned. The view is not held while the call runs.
        private func call(_ start: (WKWebView, @escaping @MainActor (String?) -> Void) -> Void) async -> String? {
            guard let view = webView, !abandoned else { return nil }
            let id = UUID()
            return await withCheckedContinuation { continuation in
                calls[id] = continuation
                start(view) { [weak self] value in
                    guard let self, let waiting = self.calls.removeValue(forKey: id) else { return }
                    waiting.resume(returning: value)
                }
            }
        }

        private func evaluate(_ script: String, in world: WKContentWorld) async -> String? {
            await call { view, done in
                view.evaluateJavaScript(script, in: nil, in: world) { result in
                    MainActor.assumeIsolated { done((try? result.get()) as? String) }
                }
            }
        }

        /// The page read once by `ExtractProductPage.js`, in its own content world: the script is one expression whose
        /// value is the page's JSON, the same file the Safari extension injects (decision 500).
        private func read() async -> ProductPage? {
            guard let script = OffscreenRules.extractionScript else { return nil }
            let value = await call { view, done in
                view.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                    MainActor.assumeIsolated { done((try? result.get()) as? String) }
                }
            }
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
            guard policy == .offline else { return nil }
            return await evaluate("String(window.__madeUpBeacon || '')", in: .page)
        }

        private func finishNavigation(_ error: PageLoadError?) {
            guard let continuation = navigation else { return }
            navigation = nil
            if error != nil { webView?.stopLoading() }
            continuation.resume(returning: error)
        }

        private func tearDown() {
            finishNavigation(.canceled)
            guard let view = webView else { return }
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            webView = nil
            Self.liveViews -= 1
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

    /// The offline rule list and the reading script, loaded once. The script, `ExtractProductPage.js`, is shared with the
    /// Safari extension, which references the same file in place (decision 500).
    @MainActor
    enum OffscreenRules {
        private static var compiled: WKContentRuleList?

        static func blockEveryRequest() async -> WKContentRuleList? {
            if let compiled { return compiled }
            // Every network scheme a page can reach: HTTP and WebSockets (decision 456).
            // WebKit's rule patterns have no alternation, so one rule per scheme.
            let rules = #"""
                [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
                 {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
                """#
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
