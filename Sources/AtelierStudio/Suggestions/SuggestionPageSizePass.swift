import AtelierCore
import Foundation

/// The pages a bulk read would ask for: one for each address, with every product that shares it.
public struct SuggestionPagePlan: Sendable {
    public struct Page: Sendable {
        public var url: URL
        public var products: [SuggestionProduct]
    }

    public var pages: [Page] = []
    /// Products whose page has no `https` address on a host the plugin declares.
    public var outOfReach = 0

    /// `source`'s furniture with no usable size and no reading of its page that stands, in the index's order, the
    /// pages refused or not loaded before last (decision 2139). A product another source lists first is left out: its
    /// page is that source's, under that source's terms.
    static func make(
        source: String, products: [SuggestionProduct], sizes: [PageSizeRecord], attempts: [PageAttempt],
        refreshDays: Int?, gate: URLGate, now: Date
    ) -> SuggestionPagePlan {
        let known = SuggestionPageSizes(sizes)
        let tried = Dictionary(attempts.map { ($0.key, $0) }, uniquingKeysWith: { _, later in later })
        var plan = SuggestionPagePlan()
        var places: [String: Int] = [:]
        var again: Set<String> = []
        for product in products {
            guard let entry = product.sources.first, entry.source == source, product.kind != nil,
                product.size?.isMatchable != true, product.sizeVariants.isEmpty,
                known.record(for: product)?.pageURL != product.pageURL
            else { continue }
            let attempt = tried[PageSizeKey(entry)].flatMap { $0.pageURL == product.pageURL ? $0 : nil }
            if attempt?.stands(refreshDays: refreshDays, now: now) == true { continue }
            guard var parts = URLComponents(string: product.pageURL) else {
                plan.outOfReach += 1
                continue
            }
            parts.fragment = nil
            guard let url = parts.url, case .allowed = gate.verdict(forFetching: url) else {
                plan.outOfReach += 1
                continue
            }
            let address = url.absoluteString
            if attempt != nil { again.insert(address) }
            if let place = places[address] {
                plan.pages[place].products.append(product)
            } else {
                places[address] = plan.pages.count
                plan.pages.append(Page(url: url, products: [product]))
            }
        }
        plan.pages =
            plan.pages.filter { !again.contains($0.url.absoluteString) }
            + plan.pages.filter { again.contains($0.url.absoluteString) }
        return plan
    }
}

/// How a bulk read went so far, and how it ended.
public struct SuggestionPageSizeSummary: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case finished, stoppedAtLimit, interrupted
        /// The source was removed or its terms no longer allow it; why, in words.
        case withdrawn(String)
        /// The store refused, or stopped answering; why, in words.
        case stopped(String)
    }

    public var status = Status.finished
    /// Pages the plan holds.
    public var planned = 0
    /// Pages asked for.
    public var asked = 0
    /// Pages read whole.
    public var read = 0
    /// Pages read that gave a size, and the products that got one.
    public var sized = 0
    public var productsSized = 0
    public var withoutSize = 0
    /// Pages `robots.txt` keeps out, or that redirect to one it does.
    public var disallowed = 0
    public var gone = 0
    public var refused = 0
    public var failed = 0
    /// What went wrong with a `robots.txt`.
    public var troubles: [String] = []

    /// Pages dealt with, one way or another.
    public var done: Int { sized + withoutSize + disallowed + gone + refused + failed }
}

/// Reads the sizes of one source's products from their own pages, in bulk (decisions 2139 to 2142): one page at a time
/// through `PluginPageAccess`, each page's HTML alone read by `ProductPageHTML`, `ListingParser` and
/// `SuggestionPageSizeReading`, the app's own reading, into the app's own `page-sizes.json`. Every page is kept as
/// soon as it is read, so a pass that stops anywhere is gone on with by the next. No model is called.
public struct SuggestionPageSizePass: Sendable {
    /// Pages in a row that do not load before the store is taken for down.
    static let maximumFailuresInARow = 5
    static let throttleWait = 60.0
    static let maximumThrottleWait = 600.0

    private let store: SuggestionStore
    private let source: String
    private let access: PluginPageAccess
    private let limit: Int?
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date

    public init(
        store: SuggestionStore, source: String, access: PluginPageAccess, limit: Int? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.source = source
        self.access = access
        self.limit = limit
        self.sleep = sleep
        self.now = now
    }

    /// Why a source's pages may not be read in bulk under `terms`, its effective ones; `nil` when they may.
    public static func refusal(of source: String, terms: SuggestionSourceTerms) -> String? {
        if !terms.mayStoreProducts {
            return "The terms of \(source) do not allow keeping its products, so no page of it is read."
        }
        switch terms.automatedAccess {
        case .allowed: return nil
        case .feed:
            return "The terms of \(source) allow automated access to its feed alone, so its pages are not read in bulk."
        case .none:
            return "The terms of \(source) allow no automated access, so its pages are not read in bulk."
        }
    }

    /// The pages to read now.
    public func plan() throws(SuggestionStoreError) -> SuggestionPagePlan {
        SuggestionPagePlan.make(
            source: source, products: try store.products(), sizes: try store.pageSizes(),
            attempts: try store.pageAttempts(),
            refreshDays: SourceRegistry.loadInstalled(store: store).source(id: source)?.terms.refreshDays,
            gate: access.gate, now: now())
    }

    /// Reads `plan`'s pages, telling `progress` after each.
    public func run(
        _ plan: SuggestionPagePlan, progress: @Sendable (SuggestionPageSizeSummary) -> Void = { _ in }
    ) async throws(SuggestionStoreError) -> SuggestionPageSizeSummary {
        var summary = SuggestionPageSizeSummary()
        summary.planned = plan.pages.count
        var listed = ListedEntries()
        var throttles = 0
        var failures = 0
        for page in plan.pages {
            if Task.isCancelled { return summary.ending(.interrupted) }
            if let limit, summary.asked >= limit { return summary.ending(.stoppedAtLimit) }
            if let why = withdrawal() { return summary.ending(.withdrawn(why)) }
            let isAllowed = await access.robots.allows(page.url)
            if Task.isCancelled { return summary.ending(.interrupted) }
            summary.troubles += await access.robots.takeTroubles()
            guard isAllowed else {
                summary.disallowed += 1
                progress(summary)
                continue
            }
            summary.asked += 1
            var answer = await fetch(page.url)
            if case .throttled(let wait) = answer {
                throttles += 1
                guard throttles < 2 else {
                    return summary.ending(.stopped("The store asked for fewer requests a second time (429)."))
                }
                guard wait <= Self.maximumThrottleWait else {
                    return summary.ending(
                        .stopped("The store asked for fewer requests (429), and for a wait of \(Int(wait)) s."))
                }
                do { try await sleep(.seconds(wait)) } catch { return summary.ending(.interrupted) }
                answer = await fetch(page.url)
                if case .throttled = answer {
                    return summary.ending(.stopped("The store asked for fewer requests a second time (429)."))
                }
            }
            // Asked again after the page: a source removed meanwhile keeps nothing of it.
            if let why = withdrawal() { return summary.ending(.withdrawn(why)) }
            var stop: SuggestionPageSizeSummary.Status?
            switch answer {
            case .canceled, .throttled: return summary.ending(.interrupted)
            case .page(let read):
                failures = 0
                summary.read += 1
                let listing = read.map(ListingParser.parse)
                let time = now()
                let sizes = page.products.compactMap { product in
                    listing.flatMap { SuggestionPageSizeReading.record(from: $0, product: product, readAt: time) }
                }
                let found = Set(sizes.map(\.key))
                let rest = attempts(
                    page.products.filter { product in
                        !product.sources.prefix(1).contains { found.contains(PageSizeKey($0)) }
                    }, .noSize)
                summary.productsSized += try store.recordPage(sizes: sizes, attempts: rest, listed: &listed)
                if sizes.isEmpty { summary.withoutSize += 1 } else { summary.sized += 1 }
            case .disallowed:
                summary.disallowed += 1
            case .gone:
                failures = 0
                summary.gone += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .gone), listed: &listed)
            case .refused(let why):
                summary.refused += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .refused), listed: &listed)
                stop = .stopped(why)
            case .failed(let why):
                failures += 1
                summary.failed += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .failed), listed: &listed)
                if failures >= Self.maximumFailuresInARow {
                    stop = .stopped("\(failures) pages in a row did not load; the last: \(why)")
                }
            }
            progress(summary)
            if let stop { return summary.ending(stop) }
        }
        return summary.ending(.finished)
    }

    // MARK: Internals

    private enum Answer {
        /// The page, or `nil` for one that no longer shows the product.
        case page(ProductPage?)
        case gone, disallowed, canceled
        case refused(String)
        case failed(String)
        case throttled(wait: Double)
    }

    private func fetch(_ url: URL) async -> Answer {
        let response: HTTPResponse
        do throws(TransportError) {
            response = try await access.pages.data(for: HTTPRequest(url: url, headers: ["Accept": "text/html"]))
        } catch {
            _ = await access.hops.takeLast()
            if await access.robots.takeRefusedRedirect() { return .disallowed }
            if error == .canceled || Task.isCancelled { return .canceled }
            return .failed(error.description)
        }
        let target = await access.hops.takeLast()
        func header(_ name: String) -> String? {
            response.headers.first { $0.key.lowercased() == name }?.value
        }
        switch response.status {
        case 200..<300: break
        case 401, 403: return .refused("The store refused a page (\(response.status)).")
        case 404, 410: return .gone
        case 429:
            let asked = header("retry-after").flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return .throttled(wait: max(asked.flatMap { $0.isFinite ? $0 : nil } ?? 0, Self.throttleWait))
        default: return .failed("The server answered with status \(response.status).")
        }
        let page = ProductPageHTML.page(
            response.body, contentType: header("content-type"), address: (target ?? url).absoluteString)
        if page.refusal != nil { return .refused("The store answered with a page that refuses automated visits.") }
        // A product no longer sold often redirects to a category's page or the home page, whose sizes are not its own.
        if let target, target.path() != url.path(), !page.jsonLD.contains(where: { $0.contains("\"Product") }) {
            return .page(nil)
        }
        return .page(page)
    }

    private func attempts(_ products: [SuggestionProduct], _ outcome: PageAttempt.Outcome) -> [PageAttempt] {
        let time = now()
        return products.compactMap { product in
            product.sources.first.map {
                PageAttempt(
                    source: $0.source, itemID: $0.itemID, pageURL: product.pageURL, outcome: outcome, readAt: time)
            }
        }
    }

    /// Why the pass may no longer read its source, as `SuggestionIndexPass` asks (decision 1593); `nil` while it may.
    private func withdrawal() -> String? {
        guard let terms = SourceRegistry.loadInstalled(store: store).source(id: source)?.terms else {
            return "The source \(source) was removed meanwhile, so the reading stopped."
        }
        return Self.refusal(of: source, terms: terms) == nil
            ? nil : "The terms of \(source) became stricter meanwhile, so the reading stopped."
    }
}

extension SuggestionPageSizeSummary {
    fileprivate func ending(_ status: Status) -> SuggestionPageSizeSummary {
        var ended = self
        ended.status = status
        return ended
    }
}
