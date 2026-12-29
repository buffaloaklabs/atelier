#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization
    import WebKit

    /// Reads a product page in a WebKit view that is in no window (decision 433). A fresh, non-persistent data store
    /// per load; no new windows, no downloads, no permissions, media only on a gesture; `http` and `https` only (and
    /// `file` under `.offline`). The page's scripts run; the reading script runs in its own content world, and on a
    /// page with a Cylindo viewer once more in the page's, for the viewers' live features alone (decision 858). The
    /// navigation must finish within 30 s; then the page is read every second, after one scroll to the bottom and back,
    /// until it holds a JSON-LD `Product` or its text is unchanged across two reads, for at most 15 s. A page that shows
    /// no model then has its 3D or AR button clicked once, the page held in place, and is read again every half second
    /// for at most 6 s, for a model the opened viewer downloads (decision 800). The whole load is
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
            /// How long a viewer opened by its button has to download its model (decision 800).
            var reveal: Duration = .seconds(6)
            var revealInterval: Duration = .milliseconds(500)
            /// How long the viewer's own page has to load and name its model (decision 1858).
            var viewerPage: Duration = .seconds(10)
        }

        let policy: Policy
        let timing: Timing
        /// Under `.offline`, handed the page's `window.__madeUpBeacon` after the read: tests' proof that requests are
        /// blocked.
        let onDebugBeacon: (@Sendable (String) -> Void)?
        /// Under `.offline`, a port on 127.0.0.1 whose `http` requests are let through: one test's listener, standing in
        /// for the host a viewer downloads its model from, since WebKit lists no `file` download among a page's
        /// resources (decision 800). `nil` everywhere else.
        let localPort: UInt16?

        public init(policy: Policy) {
            self.policy = policy
            timing = Timing()
            onDebugBeacon = nil
            localPort = nil
        }

        init(
            policy: Policy, timing: Timing = Timing(), onDebugBeacon: (@Sendable (String) -> Void)? = nil,
            localPort: UInt16? = nil
        ) {
            self.policy = policy
            self.timing = timing
            self.onDebugBeacon = onDebugBeacon
            self.localPort = policy == .offline ? localPort : nil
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
            let session = await PageSession(policy: policy, timing: timing, localPort: localPort)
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
        /// Which navigation is waited on, so the first one's time limit never ends the viewer page's.
        private var navigationNumber = 0
        private var blockedStatus: Int?
        /// The page's address once its viewer button is clicked: no main-frame navigation leaves it (decision 800).
        private var heldPage: URL?
        private var site = "The site"
        /// Every WebKit call waited on, so abandoning the session ends them all.
        private var calls: [UUID: CheckedContinuation<String?, Never>] = [:]
        private var abandoned = false
        /// The web views alive in every session: tests' proof that an abandoned session drops its view.
        static var liveViews = 0

        private let localPort: UInt16?

        init(policy: OffscreenPageLoader.Policy, timing: OffscreenPageLoader.Timing, localPort: UInt16? = nil) {
            self.policy = policy
            self.timing = timing
            self.localPort = localPort
        }

        func run(
            _ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void,
            onDebugBeacon: (@Sendable (String) -> Void)?
        ) async -> Result<ProductPage, PageLoadError> {
            defer { tearDown() }
            let started = ContinuousClock.now
            site = ProductPage.site(of: url.absoluteString)
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.applicationNameForUserAgent = BrowserIdentity.applicationName
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            if policy == .offline {
                guard let rules = await OffscreenRules.blockEveryRequest(exceptLocalPort: localPort) else {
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
                    navigationNumber += 1
                    let number = navigationNumber
                    switch policy {
                    case .live: view.load(URLRequest(url: url, timeoutInterval: 30))
                    case .offline: view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
                    }
                    Task { @MainActor [weak self, timing] in
                        try? await Task.sleep(for: timing.navigation)
                        guard let self, self.navigationNumber == number else { return }
                        self.finishNavigation(.timedOut)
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
            // A viewer that downloads its model only when opened (decision 800), with time left before the total limit.
            if let page = last, page.refusal == nil, ListingParser.parse(page).pageModels.isEmpty,
                clock.now + timing.reveal + .seconds(2) < started + timing.total
            {
                last = await revealModel(of: page)
            }
            var beacon: String?
            if onDebugBeacon != nil { beacon = await pageDebugBeacon() }
            // Last, since it leaves the page: the viewer the site keeps on a page of its own (decision 1858).
            if let page = last, page.refusal == nil, ListingParser.parse(page).pageModels.isEmpty,
                let address = page.viewerPage.flatMap(URL.init(string:)),
                clock.now + timing.viewerPage + .seconds(2) < started + timing.total
            {
                last = await models(of: page, fromViewerAt: address)
            }
            if Task.isCancelled || abandoned { return .failure(.canceled) }
            progress(.reading)
            if let onDebugBeacon, let beacon { onDebugBeacon(beacon) }
            guard let last else { return .failure(.unreachable("the page could not be read")) }
            return .success(last)
        }

        /// `page` with the model its viewer downloads once opened (decision 800): its 3D or AR button clicked once in the
        /// reading's content world, every main-frame navigation refused from then on, and the page read again until a
        /// model appears among the files it downloaded or in its `<model-viewer>`, for at most `timing.reveal`. Only
        /// the models and the button's words are taken from the later reads, since an opened viewer may cover the
        /// page; `page` as it was when the page has no such button.
        private func revealModel(of page: ProductPage) async -> ProductPage {
            heldPage = webView?.url
            guard let control = await evaluate(OffscreenRules.revealScript, in: .defaultClient), !control.isEmpty else {
                return page
            }
            var revealed = page
            revealed.viewerControl = control
            let clock = ContinuousClock()
            let deadline = clock.now + timing.reveal
            while !Task.isCancelled && !abandoned && clock.now < deadline {
                try? await Task.sleep(for: timing.revealInterval)
                guard let later = await read() else { continue }
                revealed.loadedModels = later.loadedModels
                revealed.modelViewers = later.modelViewers
                if !ListingParser.parse(revealed).pageModels.isEmpty { break }
            }
            return revealed
        }

        /// `page` with the models of its viewer's own page (decision 1858), loaded in the same view and read until it has
        /// one, for at most `timing.viewerPage`. Only the models are taken; `page` as it was when the viewer's page does
        /// not load, moves to another site or has none.
        private func models(of page: ProductPage, fromViewerAt address: URL) async -> ProductPage {
            guard let view = webView, !abandoned else { return page }
            heldPage = address
            blockedStatus = nil
            let clock = ContinuousClock()
            let deadline = clock.now + timing.viewerPage
            let failure: PageLoadError? = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    navigation = continuation
                    navigationNumber += 1
                    let number = navigationNumber
                    switch policy {
                    case .live: view.load(URLRequest(url: address, timeoutInterval: 10))
                    case .offline:
                        view.loadFileURL(address, allowingReadAccessTo: address.deletingLastPathComponent())
                    }
                    Task { @MainActor [weak self, timing] in
                        try? await Task.sleep(for: timing.viewerPage)
                        guard let self, self.navigationNumber == number else { return }
                        self.finishNavigation(.timedOut)
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.finishNavigation(.canceled) }
            }
            guard failure == nil else { return page }
            var found = page
            while !Task.isCancelled && !abandoned {
                if let viewer = await read() {
                    found.arLinks = viewer.arLinks
                    found.modelViewers = viewer.modelViewers
                    found.loadedModels = viewer.loadedModels
                    if !ListingParser.parse(found).pageModels.isEmpty { return found }
                }
                if clock.now >= deadline { break }
                try? await Task.sleep(for: timing.revealInterval)
            }
            return page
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
        /// value is the page's JSON, the same file the Safari extension injects (decision 500). A page with a Cylindo
        /// viewer is read once more in the page's own world, whose script holds each viewer's live `features`, the
        /// shopper's selection, and only that read's viewers are taken; when it fails, the first read's stay, which
        /// carry the `configuration` attribute, the page's default (decision 858).
        private func read() async -> ProductPage? {
            guard var page = await read(in: .defaultClient) else { return nil }
            if page.cylindoViewers?.isEmpty == false, let live = await read(in: .page)?.cylindoViewers, !live.isEmpty {
                page.cylindoViewers = live
            }
            return page
        }

        private func read(in world: WKContentWorld) async -> ProductPage? {
            guard let script = OffscreenRules.extractionScript else { return nil }
            let value = await call { view, done in
                view.evaluateJavaScript(script, in: nil, in: world) { result in
                    MainActor.assumeIsolated { done((try? result.get()) as? String) }
                }
            }
            guard let json = value, let data = json.data(using: .utf8),
                let page = try? ProductPage.decoded(from: data)
            else { return nil }
            return page.capped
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
            navigationFailed(error)
        }

        /// A page that sends the browser on while it loads ends its own navigation as canceled when the next begins, so
        /// that is no failure: the next page is awaited, and the navigation's limit ends one that never comes
        /// (decision 2026).
        private func navigationFailed(_ error: any Error) {
            let cause = error as NSError
            if blockedStatus == nil, cause.domain == NSURLErrorDomain, cause.code == NSURLErrorCancelled { return }
            finishNavigation(
                blockedStatus.map { .blocked(site: site, status: $0) } ?? .unreachable(error.localizedDescription))
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
        ) {
            navigationFailed(error)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
            -> WKNavigationActionPolicy
        {
            guard let frame = navigationAction.targetFrame else { return .cancel }
            // Once the viewer button is clicked, the page stays: a button that navigates leaves the page read.
            if let heldPage, frame.isMainFrame, Self.document(navigationAction.request.url) != Self.document(heldPage) {
                return .cancel
            }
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

        /// An address without its fragment: the document it names.
        private static func document(_ url: URL?) -> String? {
            guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            components.fragment = nil
            return components.string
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

        // The completion-handler form, which every SDK maps to the same selector: the macOS 27.2 SDK renamed the async
        // form (`decideMediaCapturePermissionsFor:initiatedBy:type:`), so an async method under the older name no
        // longer matched and WebKit fell back to prompting. A page read offscreen never gets the camera or microphone.
        func webView(
            _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
            decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.deny)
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

        /// The offline rules; with `port`, `http` requests to that port on 127.0.0.1 alone are let through, for one test
        /// (decision 800).
        static func blockEveryRequest(exceptLocalPort port: UInt16? = nil) async -> WKContentRuleList? {
            if port == nil, let compiled { return compiled }
            // Every network scheme a page can reach: HTTP and WebSockets (decision 456).
            // WebKit's rule patterns have no alternation, so one rule per scheme.
            var rules = #"""
                [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
                 {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}
                """#
            if let port {
                rules +=
                    #",{"trigger":{"url-filter":"^http://127\\.0\\.0\\.1:\#(port)/"},"#
                    + #""action":{"type":"ignore-previous-rules"}}"#
            }
            rules += "]"
            let list = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: port.map { "DrawingRoomOffline-\($0)" } ?? "DrawingRoomOffline",
                encodedContentRuleList: rules)
            if port == nil { compiled = list }
            return list
        }

        /// Clicks the page's 3D or AR button, the first visible one whose words name 3D, else seeing it in a room, else
        /// AR, and answers its words, or "" when it found none (decision 800). A link to another page, an AR Quick Look
        /// link and a disabled control are never clicked. The hidden view's alone: the extension's reader never clicks.
        static let revealScript = #"""
            (() => {
              const squeeze = (value) => (value || "").replace(/\s+/g, " ").trim();
              const kinds = [/\b3-?d\b/i, /\b(in|into) (your|my|a) (own )?(space|room|home)\b/i, /\b(in|with) ar\b|\bar (view|viewer)\b/i];
              const here = location.href.split("#")[0];
              const controls = Array.from(document.querySelectorAll('button, [role="button"], a, summary'))
                .filter((control) => {
                  if (control.disabled || control.getAttribute("aria-disabled") === "true") { return false; }
                  if (control.getClientRects().length === 0) { return false; }
                  if (control.tagName === "A") {
                    if ((control.getAttribute("rel") || "").split(/\s+/).includes("ar")) { return false; }
                    const href = control.getAttribute("href");
                    if (href && !/^\s*(#|javascript:)/i.test(href) && control.href.split("#")[0] !== here) { return false; }
                  }
                  return true;
                })
                .map((control) => ({
                  control: control,
                  words: squeeze(control.textContent) || squeeze(control.getAttribute("aria-label"))
                    || squeeze(control.getAttribute("title")),
                }))
                .filter((found) => found.words && found.words.length <= 60);
              for (const kind of kinds) {
                const found = controls.find((candidate) => kind.test(candidate.words));
                if (found) { found.control.click(); return found.words; }
              }
              return "";
            })();
            """#

        static let extractionScript: String? = Bundle.module.url(
            forResource: "ExtractProductPage", withExtension: "js"
        ).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
#endif
